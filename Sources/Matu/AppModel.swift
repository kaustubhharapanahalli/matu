import AppKit
import AVFoundation
import EventKit
import Foundation
import MatuCore
import MatuPlatform
import Observation
import UserNotifications

/// A message shown at the top of the menu and the library until dismissed.
struct Banner: Identifiable, Hashable {
    let id = UUID()
    var message: UserMessage
}

/// Whether macOS has granted a permission, read without asking.
enum PermissionStatus: String {
    case allowed = "Allowed"
    case denied = "Denied"
    case notAsked = "Not asked yet"
}

/// The app's state and the single place that talks to the core and platform
/// layers. Views read it and call its methods; they hold no logic of their own.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    // MARK: Settings

    private(set) var settings = AppSettings()
    /// Why settings.json could not be read; settings are the defaults, in memory.
    private(set) var settingsLoadError: (any Error)?
    private(set) var settingsSaveError: UserMessage?
    private let settingsStore = SettingsStore()

    // MARK: App-owned state

    private(set) var localState = LocalState()
    private(set) var localStateError: String?
    private var localStateWritable = true
    private let localStore = LocalStateStore()

    // MARK: Library

    private(set) var listing = MeetingListing(meetings: [], problems: [])
    private(set) var listError: UserMessage?
    private(set) var banners: [Banner] = []
    /// Meetings whose processing this session started and has not finished.
    private(set) var processingIDs: Set<String> = []
    /// The open "Who was here?" question, if any (RosterView.swift).
    var rosterQuestion: RosterQuestion?
    @ObservationIgnored var rosterWaiter: ((RosterAnswer) -> Void)?
    /// Why the inbox folder cannot be watched, for Settings. `nil` when it can.
    var inboxProblem: String?
    var selectedMeetingID: String?

    // MARK: Calendar, call apps, model server, speech

    private(set) var calendarMatch: CalendarMatch?
    /// Why the calendar cannot fill in the recorder; `nil` when it can or is not used.
    private(set) var calendarIssue: CalendarIssue?
    /// The calendar issue as one sentence, for Settings.
    var calendarNote: String? { calendarIssue.map { CalendarCallout.make($0).body } }
    private(set) var runningCallApps: [CallApp] = []
    private(set) var probe: ProbeResult?
    private(set) var detectedServers: [DetectedServer] = []
    private(set) var isProbing = false
    private(set) var speechState: SpeechModelState?
    private(set) var speechDownloadError: UserMessage?
    /// Whether the voice models are on disk; checked, never downloaded, at launch.
    private(set) var voiceModelsInstalled = false
    private(set) var voiceModelsDownloading = false
    private(set) var voiceDownloadError: UserMessage?
    /// Kept across meetings so the Core ML models load once.
    private var voiceProfiler: FluidVoiceProfiler?
    /// Shared by summaries and questions, so the model is loaded once at a time.
    @ObservationIgnored private var modelLoader: (any ModelContextPreparing)?
    @ObservationIgnored private var modelLoaderURL: URL?

    let recorder = RecorderController()
    /// People tagged in transcripts; see PersonaTagging.swift.
    let personas = PersonaModel()
    private var launched = false
    /// Why each meeting in `waitingToSummarize` is still waiting, for its
    /// page. Refreshed by the summary scheduler each minute.
    private(set) var waitReasons: [String: String] = [:]
    @ObservationIgnored private var summaryScheduler: Task<Void, Never>?
    @ObservationIgnored private let systemReader = SystemConditionsReader()

    private init() {}

    // MARK: Derived

    var store: MeetingStore { MeetingStore(root: settings.meetingsFolderURL) }
    var catalog: TemplateCatalog { TemplateCatalog(custom: localState.customTemplates) }
    var chatClient: OpenAICompatibleClient? {
        settings.baseURL.map { OpenAICompatibleClient(baseURL: $0, reasoningEffort: settings.serverPreset.reasoningEffort) }
    }
    var modelAvailability: ModelAvailability { ModelAvailability.of(saved: settings.model, probe: probe) }
    var settingsLoadWarning: String? { SettingsValidation.loadWarning(settingsLoadError) }
    var settingsIssues: [FieldIssue] { SettingsValidation.issues(settings) }

    /// The bundled MCP server, next to the app's own executable.
    var mcpExecutablePath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/matu-mcp").path
    }

    var pipelineSettings: PipelineSettings {
        PipelineSettings(model: settings.model, contextTokens: settings.contextTokens,
                         localeIdentifier: settings.localeIdentifier, defaultTemplateID: settings.defaultTemplateID)
    }

    func makePipeline() -> MeetingPipeline? {
        guard let chat = chatClient else { return nil }
        return MeetingPipeline(store: store, transcriber: AppleSpeechTranscriber(), chat: chat,
                               templates: catalog.all, voiceProfiler: activeVoiceProfiler(),
                               contextPreparer: modelContextPreparer())
    }

    /// How long the model stays loaded after a question or follow-up email.
    /// Zero: it is unloaded as soon as the answer is in, like a summary. A
    /// 26B model left loaded slowed every other app on the Mac, which
    /// matters more than a follow-up question waiting for a reload (about
    /// 15 seconds for Gemma 4 26B in Ollama, 26 in LM Studio; decided
    /// 2026-12-03, was five minutes).
    static let idleBeforeUnload: Duration = .zero

    /// Makes sure the model is loaded with enough context before a summary or
    /// a question, and frees it after. LM Studio is told the context from
    /// Settings; Ollama's context lives in the Ollama model, so it
    /// is read and planned for. MLX and custom servers have none.
    func modelContextPreparer() -> (any ModelContextPreparing)? {
        guard let url = settings.baseURL else { return nil }
        if let modelLoader, modelLoaderURL == url { return modelLoader }
        let loader: (any ModelContextPreparing)?
        switch settings.serverPreset {
        case .lmStudio: loader = LMStudioModelLoader(baseURL: url)
        case .ollama: loader = OllamaModelLoader(baseURL: url)
        case .mlx, .custom: loader = nil
        }
        modelLoader = loader
        modelLoaderURL = loader == nil ? nil : url
        return loader
    }

    /// The voice profiler when "Recognise voices" is on and the models are
    /// installed; otherwise `nil`, and no voices.json is written.
    private func activeVoiceProfiler() -> FluidVoiceProfiler? {
        guard settings.recogniseVoices, voiceModelsInstalled else { return nil }
        if let voiceProfiler { return voiceProfiler }
        let p = FluidVoiceProfiler(modelsFolder: Self.voiceModelsFolder)
        voiceProfiler = p
        return p
    }

    // MARK: Launch

    /// Runs once at launch. Asks for no permission.
    func launch() {
        guard !launched else { return }
        launched = true
        do {
            settings = try settingsStore.load()
        } catch {
            settingsLoadError = error
            settings = AppSettings()
        }
        applyTheme()
        do {
            localState = try localStore.load()
        } catch {
            localStateWritable = false
            localStateError = String(describing: error)
        }
        if let pipeline = makePipeline() {
            do { _ = try pipeline.recoverInterrupted() } catch { show(error) }
            if let days = settings.keepAudioDays {
                do { try pipeline.deleteExpiredAudio(olderThanDays: days) } catch { show(error) }
            }
        }
        refreshLibrary()
        loadPersonas()
        refreshVoiceModels()
        HotKeys.shared.register(
            toggleRecording: { [weak self] in self?.toggleRecordingFromShortcut() },
            mark: { [weak self] in self?.recorder.addMark() })
        Task {
            await refreshSpeechStatus()
            await probeServer()
        }
        startSummaryScheduler()
    }

    // MARK: Summary schedule

    /// How often waiting meetings are checked against the schedule.
    static let scheduleCheckInterval: Duration = .seconds(60)

    /// Checks the waiting meetings once a minute for as long as the app
    /// runs. Meetings left waiting by an earlier launch are picked up too.
    private func startSummaryScheduler() {
        summaryScheduler?.cancel()
        summaryScheduler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.summarizeNextWaiting()
                try? await Task.sleep(for: Self.scheduleCheckInterval)
            }
        }
    }

    /// The schedule's answer now: the Settings choice, the clock, idle time,
    /// free memory and what the model would need.
    func summaryDecision() async -> SummaryDecision {
        let needed = await (modelContextPreparer() as? any ModelMemoryEstimating)?
            .memoryNeeded(model: settings.model)
        let conditions = SystemConditions(now: Date(), idleSeconds: systemReader.idleSeconds(),
                                          availableMemory: systemReader.availableMemory(), neededMemory: needed)
        return settings.summarySchedule.decision(conditions)
    }

    /// Summarises the oldest waiting meeting if the schedule allows, one at
    /// a time and never while another run is going; the next waits for the
    /// next check, so memory is measured again after each summary.
    func summarizeNextWaiting() async {
        refreshLibrary()
        let waiting = listing.meetings.filter { $0.status == .waitingToSummarize }
            .sorted { $0.createdAt < $1.createdAt }
        waitReasons = waitReasons.filter { id, _ in waiting.contains { $0.id == id } }
        guard let next = waiting.first, processingIDs.isEmpty else { return }
        switch await summaryDecision() {
        case .wait(let reason):
            for m in waiting { waitReasons[m.id] = reason }
        case .go:
            waitReasons[next.id] = nil
            await summarizeAgain(next.id, templateID: nil, notifyWhenDone: true)
        }
    }

    /// Forces every window, the menu included, into the chosen theme, or
    /// lets them follow macOS for "Match system".
    private func applyTheme() {
        switch settings.theme.forcedAppearance {
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case nil: NSApp.appearance = nil
        }
    }

    // MARK: Banners

    func show(_ error: any Error) {
        let m = ErrorMessages.message(for: error)
        if !banners.contains(where: { $0.message == m }) { banners.append(Banner(message: m)) }
    }

    func dismiss(_ banner: Banner) { banners.removeAll { $0.id == banner.id } }

    // MARK: Settings

    /// Applies a change the user made and saves it. Settings are never saved
    /// unless this is called, so a file that failed to load is left alone.
    func updateSettings(_ change: (inout AppSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let serverChanged = next.baseURL != settings.baseURL
        let folderChanged = next.meetingsFolderURL != settings.meetingsFolderURL
        settings = next
        applyTheme()
        do {
            try settingsStore.save(settings)
            settingsSaveError = nil
        } catch {
            settingsSaveError = ErrorMessages.message(for: error)
        }
        if serverChanged { probe = nil; Task { await probeServer() } }
        if folderChanged { loadPersonas() }
    }

    // MARK: Local state

    private func mutateLocalState(_ change: (inout LocalState) -> Void) {
        change(&localState)
        guard localStateWritable else { return }
        do { try localStore.save(localState) } catch { localStateError = String(describing: error) }
    }

    func isDone(_ item: ActionItem, meetingID: String) -> Bool {
        localState.doneActions[meetingID]?.contains(item.key) ?? false
    }

    func toggleDone(_ item: ActionItem, meetingID: String) {
        mutateLocalState { s in
            var set = s.doneActions[meetingID] ?? []
            if set.contains(item.key) { set.remove(item.key) } else { set.insert(item.key) }
            s.doneActions[meetingID] = set
        }
    }

    func rename(_ speaker: Speaker, to name: String, meetingID: String) {
        mutateLocalState { s in
            var m = s.speakerNames[meetingID] ?? [:]
            m[speaker.rawValue] = name
            s.speakerNames[meetingID] = m
        }
    }

    /// Saves an edited or new template after validation.
    func saveTemplate(_ t: SummaryTemplate) throws {
        let valid = try TemplateCatalog.validated(t)
        mutateLocalState { s in
            s.customTemplates.removeAll { $0.id == valid.id }
            s.customTemplates.append(valid)
        }
    }

    /// Removes a custom template, or the edits to a built-in one.
    func revertTemplate(_ id: String) {
        mutateLocalState { s in s.customTemplates.removeAll { $0.id == id } }
    }

    // MARK: Library

    func refreshLibrary() {
        do {
            listing = try store.list()
            listError = nil
        } catch {
            listError = ErrorMessages.message(for: error)
        }
    }

    func summary(for id: String) -> Summary? { try? store.loadSummary(id: id) ?? nil }
    func hasTranscript(_ id: String) -> Bool {
        (try? store.url(for: .transcriptJSON, meetingID: id)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    func openActionCount(_ m: Meeting) -> Int {
        ActionItems.openCount(summary(for: m.id), done: localState.doneActions[m.id] ?? [])
    }

    /// Runs the pipeline for a meeting and shows a failure rather than crashing.
    func process(_ meetingID: String) async {
        processingIDs.insert(meetingID)
        defer { processingIDs.remove(meetingID); refreshLibrary() }
        guard let pipeline = makePipeline() else {
            markFailed(meetingID, message: ErrorMessages.noServerAddress.title)
            return
        }
        do {
            let settings = pipelineSettings
            let m = try await BackgroundWork.run(fullSpeed: paceSaysFullSpeed) {
                try await pipeline.process(id: meetingID, settings: settings, shouldSummarize: { [weak self] in
                    await self?.mayStartSummary(meetingID) ?? true
                }) { [weak self] _ in
                    Task { @MainActor in self?.refreshLibrary() }
                }
            }
            switch m.status {
            case .ready: notify(title: "Summary ready", body: m.title)
            case .waitingToSummarize:
                notify(title: "Transcript ready", body: m.title + ". " + (waitReasons[m.id] ?? "The summary will follow."))
            default: notify(title: "Processing finished", body: m.title)
            }
        } catch {
            markFailed(meetingID, message: ErrorMessages.message(for: error).title)
            show(error)
            notify(title: "Processing failed", body: ErrorMessages.message(for: error).title)
        }
    }

    /// Asked by a running pipeline every 30 seconds: the pace in Settings
    /// against how long the Mac has been idle.
    private var paceSaysFullSpeed: @Sendable () async -> Bool {
        { [weak self] in await self?.fullSpeedNow() ?? false }
    }

    private func fullSpeedNow() -> Bool {
        settings.processingPace.fullSpeed(idleSeconds: systemReader.idleSeconds())
    }

    /// Asked by a run once its transcript is saved. Records why it waits.
    private func mayStartSummary(_ meetingID: String) async -> Bool {
        switch await summaryDecision() {
        case .go:
            return true
        case .wait(let reason):
            waitReasons[meetingID] = reason
            return false
        }
    }

    /// Summarises from the saved transcript now, whatever the schedule says:
    /// "Summarise again", and "Summarise now" on a waiting meeting.
    func summarizeAgain(_ meetingID: String, templateID: String?, notifyWhenDone: Bool = false) async {
        processingIDs.insert(meetingID)
        waitReasons[meetingID] = nil
        defer { processingIDs.remove(meetingID); refreshLibrary() }
        guard let pipeline = makePipeline() else { return }
        do {
            let settings = pipelineSettings
            let m = try await BackgroundWork.run(fullSpeed: paceSaysFullSpeed) {
                try await pipeline.summarizeAgain(id: meetingID, settings: settings, templateID: templateID)
            }
            if notifyWhenDone, m.status == .ready { notify(title: "Summary ready", body: m.title) }
        } catch {
            show(error)
        }
    }

    /// Saves `failed` with a reason, unless the pipeline already finished the meeting.
    private func markFailed(_ id: String, message: String) {
        guard var m = try? store.load(id: id), m.status != .ready, m.status != .failed else { return }
        m.status = .failed
        m.errorMessage = message
        do { try store.save(m) } catch { show(error) }
    }

    func moveToTrash(_ id: String) {
        do { try store.moveToTrash(id: id); if selectedMeetingID == id { selectedMeetingID = nil } } catch { show(error) }
        refreshLibrary()
    }

    func renameMeeting(_ id: String, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var m = try? store.load(id: id) else { return }
        m.title = t
        do { try store.save(m) } catch { show(error) }
        refreshLibrary()
    }

    /// "Import audio or video file…": copies the file into a new meeting folder, then processes it.
    func importFile(_ file: URL) async {
        guard let id = await takeIn(file, title: file.deletingPathExtension().lastPathComponent,
                                    mode: .imported) else { return }
        selectedMeetingID = id
        await process(id)
    }

    /// Copies an audio or video file into a new meeting folder as its
    /// `mic.caf`, without processing it.
    ///
    /// - Parameters:
    ///   - file: The file to copy; it is left where it is.
    ///   - title: The meeting title.
    ///   - mode: `.imported` from the library, `.inPerson` from the inbox.
    ///   - createdAt: When the recording was made; it also orders the folder name.
    /// - Returns: The new meeting's ID, or `nil` when the file could not be
    ///   read. The failure is shown and the meeting is marked failed then.
    func takeIn(_ file: URL, title: String, mode: CaptureMode, createdAt: Date = Date()) async -> String? {
        let meeting = Meeting(id: Meeting.makeID(date: createdAt), title: title, createdAt: createdAt,
                              mode: mode, status: .recording)
        defer { refreshLibrary() }
        do {
            let folder = try store.create(meeting)
            _ = try await AudioImport.prepare(file, into: folder)
            return meeting.id
        } catch {
            show(error)
            markFailed(meeting.id, message: ErrorMessages.message(for: error).title)
            return nil
        }
    }

    // MARK: Recording

    /// Starts a recording with the calendar's suggestions applied.
    func startRecording(mode: CaptureMode, callApp: CallApp?, templateID: String?) async {
        let match = settings.useCalendar ? calendarMatch : nil
        await recorder.start(mode: mode, callApp: callApp, match: match,
                             templateID: templateID ?? match?.templateID, store: store,
                             showNotepad: settings.showNotepadWhenRecording)
        refreshLibrary()
    }

    func stopRecording() async {
        guard let id = await recorder.stop() else { refreshLibrary(); return }
        refreshLibrary()
        // Asked before processing: the answer sets the voice count and names.
        await askWhoWasHere(id)
        await process(id)
        recorder.finishedProcessing()
    }

    private func toggleRecordingFromShortcut() {
        Task {
            switch recorder.phase {
            case .idle:
                let apps = CallAppDetector.runningCallApps()
                let mode = RecordChoice.detectedMode(runningCallApps: apps.map(\.name))
                await startRecording(mode: mode, callApp: mode == .call ? apps.first : nil, templateID: nil)
            case .recording, .paused:
                await stopRecording()
            default: break
            }
        }
    }

    /// Refreshes what the Ready menu suggests. Reads the calendar only when
    /// access was already granted, so opening the menu never prompts.
    func refreshSuggestions() async {
        runningCallApps = CallAppDetector.runningCallApps()
        guard settings.useCalendar else { calendarMatch = nil; calendarIssue = nil; return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            await readCalendar()
        case .notDetermined:
            calendarIssue = .notAsked
        default:
            calendarMatch = nil
            calendarIssue = .denied
        }
    }

    /// Asks for calendar access and reads events. Called only from a button the
    /// user clicks: Settings' "Allow calendar access" or the recorder's callout.
    func requestCalendarAccess() async {
        await readCalendar()
    }

    private func readCalendar() async {
        let now = Date()
        do {
            let events = try await EventKitCalendarSource().events(
                from: now.addingTimeInterval(-CalendarMatcher.leadTime - 3 * 3600),
                to: now.addingTimeInterval(CalendarMatcher.leadTime + 3600))
            let matcher = CalendarMatcher(templates: catalog.all, defaultTemplateID: settings.defaultTemplateID)
            calendarMatch = matcher.match(events: events, at: now, mode: runningCallApps.isEmpty ? .inPerson : .call)
            calendarIssue = nil
        } catch {
            calendarMatch = nil
            calendarIssue = EKEventStore.authorizationStatus(for: .event) == .fullAccess
                ? .failed(ErrorMessages.message(for: error).detail) : .denied
        }
    }

    var consentText: String {
        ConsentMessage.render(settings.consentMessage, attendees: recorder.meeting?.attendees ?? calendarMatch?.attendees ?? [])
    }

    // MARK: Model server

    func probeServer() async {
        guard let url = settings.baseURL else { probe = nil; return }
        isProbing = true
        probe = await ModelServerProbe.probe(url)
        isProbing = false
    }

    func detectServers() async {
        isProbing = true
        detectedServers = await ModelServerProbe.detect()
        isProbing = false
    }

    var availableModels: [String] {
        if case .reachable(let models) = probe { return models }
        return []
    }

    // MARK: Model downloads (Ollama)

    /// The model being downloaded into Ollama; `nil` when none is.
    private(set) var downloadingModel: String?
    /// How far that download is.
    private(set) var downloadProgress: ModelDownloadProgress?
    /// The outcome of the last download, for Settings: done, or why it failed.
    private(set) var downloadNote: String?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?

    /// Downloads `name` into Ollama, one model at a time. Only ever called
    /// from a Download button in Settings. The model list is read again
    /// afterwards; the chosen model is never changed, because Matu never
    /// picks a model for the user.
    func downloadModel(_ name: String) {
        guard downloadingModel == nil, settings.serverPreset == .ollama, let url = settings.baseURL else { return }
        let model = name.trimmingCharacters(in: .whitespaces)
        downloadingModel = model
        downloadProgress = ModelDownloadProgress()
        downloadNote = nil
        downloadTask = Task { [weak self] in
            let note: String
            do {
                try await OllamaModelDownloader(baseURL: url).download(model) { p in
                    Task { @MainActor in self?.downloadProgress = p }
                }
                note = "Downloaded \(model). Choose it as the model above to use it."
            } catch is CancellationError {
                note = "The download of \(model) was stopped."
            } catch let e as ModelDownloadError {
                note = e.description
            } catch {
                note = ErrorMessages.message(for: error).detail
            }
            guard let self else { return }
            self.downloadingModel = nil
            self.downloadProgress = nil
            self.downloadNote = note
            self.downloadTask = nil
            await self.probeServer()
        }
    }

    /// Stops the download in progress.
    func cancelModelDownload() {
        downloadTask?.cancel()
    }

    // MARK: Speech model

    func refreshSpeechStatus() async {
        let state = await AppleSpeechTranscriber.modelStatus(for: Locale(identifier: settings.localeIdentifier))
        speechState = SpeechModelState(rawValue: state.rawValue)
    }

    /// Only ever called from the "Download speech model" button.
    func downloadSpeechModel() async {
        speechState = .downloading
        speechDownloadError = nil
        do {
            try await AppleSpeechTranscriber.installModel(for: Locale(identifier: settings.localeIdentifier))
        } catch {
            speechDownloadError = ErrorMessages.message(for: error)
        }
        await refreshSpeechStatus()
    }

    // MARK: Voice models

    static var voiceModelsFolder: URL { FluidVoiceProfiler.modelsFolder(in: FluidVoiceProfiler.defaultModelsRoot) }

    func refreshVoiceModels() {
        voiceModelsInstalled = FluidVoiceProfiler.isInstalled(in: Self.voiceModelsFolder)
    }

    /// Whether voices can be told apart now, for wording that must not
    /// promise more than the pipeline does.
    var voiceRecognition: VoiceRecognition {
        VoiceRecognition.of(enabled: settings.recogniseVoices, installed: voiceModelsInstalled)
    }

    /// The in-context "set up voices" button: downloads the models when they
    /// are missing (only on this click), then turns Recognise voices on.
    func setUpVoiceRecognition() async {
        if !voiceModelsInstalled { await downloadVoiceModels() }
        if voiceModelsInstalled { updateSettings { $0.recogniseVoices = true } }
    }

    /// Downloads the voice models; only ever reached from a button the user
    /// clicks, through ``setUpVoiceRecognition()``.
    func downloadVoiceModels() async {
        voiceModelsDownloading = true
        voiceDownloadError = nil
        do {
            try await FluidVoiceProfiler.download(to: FluidVoiceProfiler.defaultModelsRoot)
        } catch {
            voiceDownloadError = ErrorMessages.message(for: error)
        }
        voiceModelsDownloading = false
        refreshVoiceModels()
    }

    // MARK: Permissions (read without prompting)

    var microphoneStatus: PermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    /// Preflight only: macOS gives no separate "not asked" answer here.
    var screenAudioStatus: PermissionStatus { CGPreflightScreenCaptureAccess() ? .allowed : .notAsked }

    var calendarStatus: PermissionStatus {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    func open(_ action: SuggestedAction, meetingID: String? = nil) {
        func pane(_ anchor: String) {
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                NSWorkspace.shared.open(u)
            }
        }
        switch action {
        case .openMicrophoneSettings: pane("Privacy_Microphone")
        case .openScreenRecordingSettings: pane("Privacy_ScreenCapture")
        case .openCalendarSettings: pane("Privacy_Calendars")
        case .downloadSpeechModel, .openSettings: WindowRouter.shared.open("settings")
        case .summarizeAgain:
            if let id = meetingID ?? selectedMeetingID { Task { await summarizeAgain(id, templateID: nil) } }
        @unknown default: break
        }
    }

    // MARK: Notifications

    private var notificationsAsked = false

    /// Posts a notification; asks for permission the first time one is sent.
    func notify(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        Task {
            if !notificationsAsked {
                notificationsAsked = true
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
