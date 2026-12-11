import AppKit
import MatuCore
import SwiftUI

/// The Settings window. Every control writes through `AppModel.updateSettings`,
/// so nothing is saved until the user changes something.
struct SettingsView: View {
    let model: AppModel
    @ViewState private var addressText = ""
    @ViewState private var contextText = ""
    @ViewState private var editing: SummaryTemplate?
    @ViewState private var copiedMCP = false
    @AppStorage("nameOtherPerson") private var nameOtherPerson = true

    private static let languages = TranscriptionLanguage.all.map(\.identifier)

    /// The panes, in sidebar order. Why: one scroll of every setting was
    /// too long to find anything in; each pane now answers one question.
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General", recording = "Recording", summaries = "Summaries"
        case people = "People & Voices", privacy = "Privacy & Storage", advanced = "Advanced"
        var id: String { rawValue }
        var icon: LineIcon {
            switch self {
            case .general: .gear
            case .recording: .mic
            case .summaries: .sum
            case .people: .people
            case .privacy: .lock
            case .advanced: .dots
            }
        }
    }

    @AppStorage("settingsPane") private var pane: Pane = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.ros(.line)).frame(width: Theme.Stroke.hairline)
            paneForm
        }
        .background(Color.ros(.page))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Pane.allCases) { p in
                Button { pane = p } label: {
                    HStack(spacing: 8) {
                        LineIconView(icon: p.icon).foregroundStyle(Color.ros(.muted))
                        Text(p.rawValue).font(Ros.font(points: 13, semibold: pane == p))
                            .foregroundStyle(Color.ros(.text))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(pane == p ? Color.ros(.focusFill) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == p ? .isSelected : [])
            }
            Button { WindowRouter.shared.open("about") } label: {
                HStack(spacing: 8) {
                    LineIconView(icon: .book)
                    Text("How Matu works").font(Ros.font(points: 13))
                }
                .foregroundStyle(Color.ros(.accent))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
            Spacer()
        }
        .padding(.horizontal, 8).padding(.vertical, 12)
        .frame(width: 200)
        .background(Color.ros(.panel).ignoresSafeArea())
    }

    private var paneForm: some View {
        Form {
            if let w = model.settingsLoadWarning {
                Section { Label { Text(w).rosText(.m, .badInk) } icon: { Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark)) } }
            }
            if let e = model.settingsSaveError {
                Section { MessageView(message: e, model: model) }
            }
            if let e = model.localStateError {
                Section { Label { Text(e).rosText(.m, .badInk) } icon: { Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark)) } }
            }
            switch pane {
            case .general:
                appearanceSection
                calendarSection
                inboxSection
            case .recording:
                transcriptionSection
                permissionsSection
            case .summaries:
                modelSection
                if model.settings.serverPreset == .ollama { downloadSection }
                paceSection
                scheduleSection
                templatesSection
            case .people:
                peopleSection
            case .privacy:
                storageSection
            case .advanced:
                mcpSection
            }
        }
        .formStyle(RosFormStyle(title: pane.rawValue))
        .background(Color.ros(.page))
        .onAppear {
            addressText = model.settings.customBaseURL?.absoluteString ?? ""
            contextText = String(model.settings.contextTokens)
        }
        .sheet(item: $editing) { t in TemplateEditorSheet(model: model, template: t) }
    }

    private func issue(_ f: FieldIssue.Field) -> String? {
        model.settingsIssues.first { $0.field == f }?.message
    }

    // MARK: Model server

    private var appearanceSection: some View {
        Section("Appearance") {
            row("Theme") { Picker("Theme", selection: Binding(get: { model.settings.theme },
                                               set: { t in model.updateSettings { $0.theme = t } })) {
                Text("Light").tag(ThemeChoice.light)
                Text("Dark").tag(ThemeChoice.dark)
                Text("Match system").tag(ThemeChoice.system)
            } }
        }
    }

    private var modelSection: some View {
        Section {
            row("Server") { Picker("Server", selection: Binding(get: { model.settings.serverPreset },
                                                set: { p in model.updateSettings { $0.serverPreset = p } })) {
                ForEach(ModelServerPreset.allCases, id: \.self) { Text($0.label).tag($0) }
            } }
            if model.settings.serverPreset == .custom {
                row("Address") { TextField("Address", text: $addressText, prompt: Text("http://localhost:1234/v1")).frame(width: 260) }
                    .onSubmit(applyAddress)
                if let p = SettingsValidation.addressProblem(addressText) { warn(p) }
            } else if let u = model.settings.serverPreset.defaultBaseURL {
                LabeledContent("Address", value: u.absoluteString)
            }
            HStack(spacing: 8) {
                row("Model") { Picker("Model", selection: Binding(get: { model.settings.model },
                                                   set: { m in model.updateSettings { $0.model = m } })) {
                    if !model.availableModels.contains(model.settings.model) {
                        Text(model.settings.model.isEmpty ? "Pick from the server's list" : "\(model.settings.model) (not on server)")
                            .tag(model.settings.model)
                    }
                    ForEach(model.availableModels, id: \.self) { Text($0).tag($0) }
                } }
                Button(model.isProbing ? "Testing…" : "Test") { Task { await model.probeServer() } }
                    .disabled(model.isProbing)
            }
            if let m = model.modelAvailability.message { warn(m) }
            row("Context length (tokens)") { TextField("Context length (tokens)", text: $contextText).frame(width: 90) }
                .onSubmit(applyContext)
            if let p = issue(.contextTokens) { warn(p) }
            Button("Find servers on this Mac") { Task { await model.detectServers() } }
            ForEach(model.detectedServers, id: \.baseURL) { s in
                HStack {
                    Text("\(s.preset.label) · \(s.models.count) models").font(Ros.font(.s))
                    Spacer()
                    Button("Use") { model.updateSettings { $0.serverPreset = s.preset } }.controlSize(.small)
                }
            }
        } header: {
            Text("Summaries · local model")
        } footer: {
            Text("The model list is read from the server's /v1/models. The meeting text is sent only to this address. Matu never picks a model for you.")
        }
    }

    // MARK: Model downloads

    @ViewState private var otherModelName = ""

    private var downloadSection: some View {
        Section {
            ForEach(OllamaLibrary.recommended, id: \.name) { r in
                HStack(alignment: .firstTextBaseline) {
                    SettingLabel("\(r.label) · \(r.size)", r.note)
                    Spacer()
                    if let installed = OllamaLibrary.installedName(of: r.name, in: model.availableModels) {
                        Text(installed == r.name ? "Installed" : "Installed as \(installed)")
                            .font(Ros.font(.s)).foregroundStyle(Color.ros(.muted))
                    } else {
                        Button("Download") { model.downloadModel(r.name) }
                            .disabled(model.downloadingModel != nil || !serverReachable)
                    }
                }
            }
            HStack {
                TextField("Other model", text: $otherModelName, prompt: Text("Name from ollama.com/library, e.g. qwen3:8b"))
                    .onSubmit(downloadOther)
                Button("Download", action: downloadOther)
                    .disabled(model.downloadingModel != nil || !serverReachable
                              || OllamaLibrary.nameProblem(otherModelName) != nil)
            }
            if !otherModelName.trimmingCharacters(in: .whitespaces).isEmpty,
               let p = OllamaLibrary.nameProblem(otherModelName) { warn(p) }
            if let name = model.downloadingModel {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Downloading \(name)")
                        Spacer()
                        Button("Stop") { model.cancelModelDownload() }.controlSize(.small)
                    }
                    if let f = model.downloadProgress?.fraction {
                        ProgressView(value: f)
                        Text(downloadDetail).font(Ros.font(.s)).foregroundStyle(Color.ros(.muted))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            if let note = model.downloadNote {
                Text(note).font(Ros.font(.s))
            }
            if !serverReachable {
                Text("Start Ollama, then choose Test above to download models.")
                    .font(Ros.font(.s)).foregroundStyle(Color.ros(.muted))
            }
        } header: {
            Text("Download models")
        } footer: {
            Text("Ollama downloads the model from its library. A new model is not chosen for you; pick it as the model above.")
        }
    }

    private var serverReachable: Bool {
        if case .reachable = model.probe { return true }
        return false
    }

    private var downloadDetail: String {
        guard let p = model.downloadProgress, p.total > 0 else { return "" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        return "\(f.string(fromByteCount: p.completed)) of \(f.string(fromByteCount: p.total))"
    }

    private func downloadOther() {
        guard OllamaLibrary.nameProblem(otherModelName) == nil else { return }
        model.downloadModel(otherModelName)
        otherModelName = ""
    }

    private func applyAddress() {
        let t = addressText.trimmingCharacters(in: .whitespaces)
        guard SettingsValidation.addressProblem(t) == nil, let u = URL(string: t) else { return }
        model.updateSettings { $0.customBaseURL = u }
    }

    private func applyContext() {
        guard let n = Int(contextText.trimmingCharacters(in: .whitespaces)) else { return }
        model.updateSettings { $0.contextTokens = n }
    }

    // MARK: Processing pace

    private var paceSection: some View {
        let p = model.settings.processingPace
        return Section {
            row("Work") { Picker("Work", selection: pace(\.mode)) {
                ForEach(ProcessingPace.Mode.allCases, id: \.self) { Text($0.label).tag($0) }
            } }
            if p.mode == .gentleUntilIdle {
                row("Idle for") { Picker("Idle for", selection: pace(\.idleMinutes)) {
                    let choices = Self.idleChoices.contains(p.idleMinutes)
                        ? Self.idleChoices : [p.idleMinutes] + Self.idleChoices
                    ForEach(choices, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                } }
            }
        } header: {
            Text("Processing speed")
        } footer: {
            Text("Gentle transcription takes longer and leaves the fast cores to your other apps. "
                 + "Summaries are written by the model server at its own speed, so choose when they run below.")
        }
    }

    private func pace<T>(_ key: WritableKeyPath<ProcessingPace, T>) -> Binding<T> {
        Binding(get: { model.settings.processingPace[keyPath: key] },
                set: { v in model.updateSettings { $0.processingPace[keyPath: key] = v } })
    }

    // MARK: When to summarise

    private static let idleChoices = [1, 5, 10, 15, 30, 60]

    private var scheduleSection: some View {
        let s = model.settings.summarySchedule
        return Section {
            row("Summarise") { Picker("Summarise", selection: schedule(\.when)) {
                ForEach(SummarySchedule.When.allCases, id: \.self) { Text($0.label).tag($0) }
            } }
            switch s.when {
            case .rightAway:
                EmptyView()
            case .whenIdle:
                row("Idle for") { Picker("Idle for", selection: schedule(\.idleMinutes)) {
                    let choices = Self.idleChoices.contains(s.idleMinutes)
                        ? Self.idleChoices : [s.idleMinutes] + Self.idleChoices
                    ForEach(choices, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                } }
            case .afterTime:
                row("After") { DatePicker("After", selection: time(\.startMinute), displayedComponents: .hourAndMinute) }
            case .betweenTimes:
                row("From") { DatePicker("From", selection: time(\.startMinute), displayedComponents: .hourAndMinute) }
                row("To") { DatePicker("To", selection: time(\.endMinute), displayedComponents: .hourAndMinute) }
            }
            Toggle("Wait until the model fits in free memory", isOn: schedule(\.waitForMemory))
        } header: {
            Text("When to summarise")
        } footer: {
            Text("A waiting meeting can be summarised at once from its page.")
        }
    }

    private func schedule<T>(_ key: WritableKeyPath<SummarySchedule, T>) -> Binding<T> {
        Binding(get: { model.settings.summarySchedule[keyPath: key] },
                set: { v in model.updateSettings { $0.summarySchedule[keyPath: key] = v } })
    }

    /// A time of day stored as minutes after midnight, shown as a clock.
    private func time(_ key: WritableKeyPath<SummarySchedule, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding(
            get: {
                let m = model.settings.summarySchedule[keyPath: key]
                return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let c = calendar.dateComponents([.hour, .minute], from: d)
                model.updateSettings { $0.summarySchedule[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0) }
            })
    }

    // MARK: Templates

    private var templatesSection: some View {
        Section("Summary templates") {
            ForEach(model.catalog.all, id: \.id) { t in
                HStack {
                    Text(t.name)
                    if t.id == model.settings.defaultTemplateID { Text("· default").foregroundStyle(Color.ros(.muted)) }
                    if model.catalog.isEdited(t.id) { Text("· edited").foregroundStyle(Color.ros(.muted)) }
                    Spacer()
                    if t.id != model.settings.defaultTemplateID {
                        Button("Make default") { model.updateSettings { $0.defaultTemplateID = t.id } }.controlSize(.small)
                    }
                    Button("Edit prompt") { editing = t }.controlSize(.small)
                }
            }
            Button("New template…") {
                editing = SummaryTemplate(id: model.catalog.newID(for: "New template"), name: "New template",
                                          sections: ["Decisions", "Action items"])
            }
        }
    }

    // MARK: Transcription

    private var transcriptionSection: some View {
        Section("Transcription & recording") {
            row("Language") { Picker("Language", selection: Binding(get: { model.settings.localeIdentifier },
                                                  set: { l in
                                                      model.updateSettings { $0.localeIdentifier = l }
                                                      Task { await model.refreshSpeechStatus() }
                                                  })) {
                let ids = Self.languages.contains(model.settings.localeIdentifier)
                    ? Self.languages : [model.settings.localeIdentifier] + Self.languages
                ForEach(ids, id: \.self) { Text(ErrorMessages.languageName($0)).tag($0) }
            } }
            HStack {
                let lang = ErrorMessages.languageName(model.settings.localeIdentifier)
                if let st = model.speechState {
                    let s = SpeechModelText.status(st, language: lang)
                    Text("Speech model: \(s.text)")
                    Spacer()
                    if s.offerDownload {
                        Button("Download speech model") { Task { await model.downloadSpeechModel() } }
                    }
                } else {
                    Text("Speech model: checking…")
                }
            }
            if let e = model.speechDownloadError { MessageView(message: e, model: model) }
            LabeledContent("Microphone", value: "System default")
            Toggle("Show the notepad when recording starts",
                   isOn: Binding(get: { model.settings.showNotepadWhenRecording },
                                 set: { v in model.updateSettings { $0.showNotepadWhenRecording = v } }))
            Toggle("Ask to record when a call starts",
                   isOn: Binding(get: { model.settings.askToRecordCalls },
                                 set: { v in model.updateSettings { $0.askToRecordCalls = v } }))
            LabeledContent("Start / stop shortcut", value: "⇧⌘R")
            LabeledContent("Mark shortcut", value: "⌘⇧M")
        }
    }

    // MARK: Calendar and consent

    private var calendarSection: some View {
        Section("Calendar, consent & other tools") {
            Toggle(isOn: Binding(get: { model.settings.useCalendar },
                                 set: { v in model.updateSettings { $0.useCalendar = v } })) {
                SettingLabel("Use my calendar",
                             "Reads macOS Calendar on this Mac to fill in the title, attendees and template. Nothing is uploaded.")
            }
            if model.settings.useCalendar {
                if model.calendarStatus == .notAsked {
                    Button("Allow calendar access") { Task { await model.requestCalendarAccess() } }
                }
                if let n = model.calendarNote { Text(n).rosText(.s, .muted) }
            }
            Toggle(isOn: $nameOtherPerson) {
                SettingLabel("Name the other person on one-to-one calls",
                             "“Others” becomes the attendee's name when the event has exactly one other person")
            }
            VStack(alignment: .leading) {
                Text("Consent message")
                TextEditor(text: Binding(get: { model.settings.consentMessage },
                                         set: { v in model.updateSettings { $0.consentMessage = v } }))
                    .font(Ros.font(points: 13.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color.ros(.page), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small).strokeBorder(Color.ros(.line)))
                    .frame(height: 72)
                Text("Copied by the recorder's “Copy consent message” link, to paste into the call chat")
                    .rosText(.s, .muted)
                if let p = issue(.consentMessage) { warn(p) }
            }
        }
    }

    // MARK: MCP

    /// People, and voice recognition. Internal, not private, so a
    /// render harness can show it without the permission rows.
    var peopleSection: some View {
        Group {
            Section {
                LabeledContent {
                    Button("Open People") { WindowRouter.shared.open("people") }
                } label: {
                    SettingLabel("People", "\(peopleCount). Their names and roles go into summaries.")
                }
                Toggle(isOn: Binding(get: { model.settings.askWhoWasHere },
                                     set: { v in model.updateSettings { $0.askWhoWasHere = v } })) {
                    SettingLabel("Ask who was here after recording", "Before transcribing, Matu asks who was there.")
                }
                .help("The answer sets how many voices to listen for and the names in the summary.")
            }
            Section {
                Toggle(isOn: Binding(get: { model.settings.recogniseVoices && model.voiceModelsInstalled },
                                     set: { v in model.updateSettings { $0.recogniseVoices = v } })) {
                    SettingLabel("Recognise voices",
                                 "Tells apart the people on the call track, on this Mac, and suggests names from voices you have tagged before.")
                }
                .disabled(!model.voiceModelsInstalled)
                if !model.voiceModelsInstalled {
                    LabeledContent {
                        if model.voiceModelsDownloading {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Download and turn on") {
                                Task { await model.setUpVoiceRecognition() }
                            }
                            .buttonStyle(SmallButtonStyle(fill: .primary))
                        }
                    } label: {
                        SettingLabel("Voice models",
                                     "About 22 MB from Hugging Face (FluidInference/speaker-diarization-coreml, CC BY 4.0). "
                                         + "Nothing downloads until you click.")
                    }
                }
                if let e = model.voiceDownloadError { MessageView(message: e, model: model) }
            }
            Section {
                LabeledContent {
                    Button("See in People") { WindowRouter.shared.open("people") }.buttonStyle(LinkButtonStyle())
                } label: {
                    SettingLabel("Voices learnt", PersonVoiceCard.learntSummary(model.personas.book.personas))
                }
            }
        }
    }

    private var peopleCount: String {
        let n = model.personas.book.personas.count
        return n == 1 ? "1 person" : "\(n) people"
    }

    private var mcpSection: some View {
        Section {
            Text("Claude Code and other MCP clients can search and read meetings on this Mac. Read-only. Nothing runs until an AI tool starts it.")
                .rosText(.s, .muted)
            Text(MCPConfig.json(executablePath: model.mcpExecutablePath))
                .font(Ros.mono(.s)).textSelection(.enabled)
            HStack {
                Button(copiedMCP ? "Copied" : "Copy setup command") {
                    copy(MCPConfig.setupCommand(executablePath: model.mcpExecutablePath))
                    copiedMCP = true
                }
                Button("Copy JSON") { copy(MCPConfig.json(executablePath: model.mcpExecutablePath)) }
            }
        } header: {
            Text("AI tools (MCP)")
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        Section("Storage") {
            HStack {
                LabeledContent("Meetings folder", value: model.settings.meetingsFolder)
                Button("Change…") { chooseFolder() }
            }
            if let p = issue(.meetingsFolder) { warn(p) }
            let current = KeepAudioOption.from(days: model.settings.keepAudioDays)
            row("Keep audio") { Picker("Keep audio", selection: Binding(get: { current }, set: { o in
                if let o { model.updateSettings { $0.keepAudioDays = o.days } }
            })) {
                if current == nil, let d = model.settings.keepAudioDays {
                    Text("\(d) days (set in settings.json)").tag(KeepAudioOption?.none)
                }
                ForEach(KeepAudioOption.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
            } }
        }
    }

    // MARK: Inbox

    private var inboxSection: some View {
        Section {
            Toggle("Import recordings from the inbox folder",
                   isOn: Binding(get: { model.settings.watchInbox },
                                 set: { v in model.updateSettings { $0.watchInbox = v } }))
            HStack {
                LabeledContent("Inbox folder", value: InboxRules.displayPath(model.settings.inboxFolder))
                Button("Change…") { chooseInboxFolder() }
                Button("Show in Finder") { NSWorkspace.shared.open(model.settings.inboxFolderURL) }
                    .disabled(!FileManager.default.fileExists(atPath: model.settings.inboxFolderURL.path))
            }
            if let p = issue(.inboxFolder) { warn(p) }
            if model.settings.watchInbox, let p = model.inboxProblem { warn(p) }
        } header: {
            Text("Phone recordings")
        } footer: {
            Text("On your iPhone, share a recording and choose Save to Files → iCloud Drive → Matu Inbox. Matu imports it as an in-person meeting, then moves it to the Imported folder.")
        }
    }

    private func chooseInboxFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
        model.updateSettings { $0.inboxFolder = path }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
        model.updateSettings { $0.meetingsFolder = path }
        model.refreshLibrary()
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section("Permissions") {
            permission("Microphone", model.microphoneStatus, .openMicrophoneSettings, note: "Every recording")
            permission("Screen & System Audio Recording", model.screenAudioStatus, .openScreenRecordingSettings,
                       note: "Needed for online calls only")
            permission("Calendar", model.calendarStatus, .openCalendarSettings, note: "Optional")
            Text("macOS asks for each one the first time it is needed, never at launch.")
                .rosText(.s, .muted)
        }
    }

    private func permission(_ name: String, _ s: PermissionStatus, _ a: SuggestedAction, note: String) -> some View {
        HStack {
            SettingLabel(name, note)
            Spacer()
            Label {
                Text(s.rawValue).rosText(.m, s == .allowed ? .goodInk : .muted)
            } icon: {
                Image(systemName: s == .allowed ? "checkmark.circle" : "circle.dashed")
                    .foregroundStyle(Color.ros(s == .allowed ? .goodMark : .muted))
            }
            Button("Open System Settings") { model.open(a) }.controlSize(.small)
        }
    }

    /// A control on the right of its title, as the design's rows are.
    private func row<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        LabeledContent { control().labelsHidden().fixedSize() } label: { SettingLabel(title) }
    }

    private func warn(_ s: String) -> some View {
        Label { Text(s).rosText(.s, .badInk) } icon: {
            Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// Edits a template's name, sections and instructions; checked by
/// `TemplateCatalog.validated` before it is saved.
struct TemplateEditorSheet: View {
    let model: AppModel
    @ViewState var template: SummaryTemplate
    @ViewState private var sectionsText = ""
    @ViewState private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, template: SummaryTemplate) {
        self.model = model
        _template = ViewState(initialValue: template)
        _sectionsText = ViewState(initialValue: template.sections.joined(separator: "\n"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit template").font(Ros.font(.m, semibold: true))
            TextField("Name", text: $template.name)
            Text("Sections, one per line").font(Ros.font(.s))
            TextEditor(text: $sectionsText).frame(height: 120)
            Text("Extra instructions for the model").font(Ros.font(.s))
            TextEditor(text: $template.instructions).frame(height: 80)
            if let error { Text(error).rosText(.s, .badInk) }
            HStack {
                if model.catalog.isEdited(template.id) || !BuiltInTemplates.all.contains(where: { $0.id == template.id })
                    && model.catalog.template(template.id) != nil {
                    Button(BuiltInTemplates.all.contains { $0.id == template.id } ? "Restore built-in" : "Delete",
                           role: .destructive) {
                        model.revertTemplate(template.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    var t = template
                    t.sections = sectionsText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    while t.sections.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { t.sections.removeLast() }
                    do {
                        try model.saveTemplate(t)
                        dismiss()
                    } catch {
                        self.error = String(describing: error)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 460)
    }
}

/// "How Matu works": an overview of what Matu does with a meeting.
struct HowItWorksView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s5)) {
            VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                Text("How Matu works").rosText(.xl, semibold: true)
                Text("Everything happens on this Mac. Nothing is uploaded.").rosText(.m, .muted)
            }
            VStack(alignment: .leading, spacing: Ros.space(.s4)) {
                step(.recordCall, "Record",
                     "Your microphone and the call's audio are saved as two tracks, so your own lines are always yours.")
                step(nil, "Transcribe",
                     "macOS speech recognition turns the audio into text, in the language you chose in Settings.",
                     symbol: "text.alignleft")
                step(nil, "Tell voices apart",
                     "When Recognise voices is on, Matu splits the call track into voices and suggests names "
                     + "from voices you tagged before.", symbol: "person.2", note: "optional")
                step(.summarizeAgain, "Summarise",
                     "A model app on this Mac, such as Ollama or LM Studio, writes the summary and the action items.")
            }
            Text("Meetings are plain files in your meetings folder. You can open, move or delete them in Finder.")
                .rosText(.s, .muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Ros.space(.s3))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ros(.band), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            Text("Tip: wear headphones on calls so your mic does not pick up the other side.").rosText(.s, .muted)
        }
        .padding(Ros.space(.s6))
        .frame(width: 480, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.ros(.page))
    }

    private func step(_ glyph: Glyph?, _ title: String, _ text: String, symbol: String = "",
                      note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s3)) {
            Group {
                if let glyph { GlyphIcon(glyph: glyph, size: 16) } else { Image(systemName: symbol) }
            }
            .foregroundStyle(Color.ros(.accent)).frame(width: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Ros.space(.s1)) {
                    Text(title).rosText(.m, semibold: true)
                    if let note { Text("· \(note)").rosText(.s, .muted) }
                }
                Text(text).rosText(.m).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
