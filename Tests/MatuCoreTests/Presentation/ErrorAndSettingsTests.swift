import Foundation
import Testing
@testable import MatuCore

@Suite("Error messages")
struct ErrorMessagesTests {
    @Test("A recording that stopped on a failure says the audio up to then is kept, not that it was lost")
    func captureFailureTitle() {
        let m = ErrorMessages.message(for: CaptureError.writeFailed("mic.caf: The microphone changed"))
        #expect(m.title == "Recording stopped early")
        #expect(m.detail == "mic.caf: The microphone changed. The audio recorded until then is saved; choose Process again on the meeting to transcribe it.")
    }

    /// One value of every case of every mapped error type.
    static let everyError: [any Error] = [
        CaptureError.permissionDenied(.microphone), CaptureError.permissionDenied(.systemAudio),
        CaptureError.alreadyRecording, CaptureError.notRecording, CaptureError.writeFailed("disk full"),
        TranscriptionError.modelNotInstalled(localeIdentifier: "en_US"),
        TranscriptionError.unsupportedLocale(localeIdentifier: "xx_XX"),
        TranscriptionError.unreadableAudio("not audio"),
        ChatModelError.serverUnreachable(URL(string: "http://localhost:1234/v1")!),
        ChatModelError.modelNotFound(requested: "big", available: ["small"]),
        ChatModelError.http(status: 500, body: "boom"), ChatModelError.badResponse("no choices"),
        ChatModelError.timedOut(URL(string: "http://localhost:11434/v1")!, seconds: 600),
        ChatModelError.answerCutOff(maxTokens: 6666), ChatModelError.answerCutOff(maxTokens: nil),
        SummaryError.noSpeech, SummaryError.invalidJSON("x"), SummaryError.missingSection("Decisions"),
        SummaryError.unexpectedSection("X"), SummaryError.duplicateSection("X"), SummaryError.invalidTime("99"),
        SummaryError.timeOutOfRange("99:00", duration: 60), SummaryError.noteIndexOutOfRange(3, noteCount: 1),
        SummaryError.duplicateNoteIndex(1), SummaryError.contextTooSmall(contextTokens: 100, needed: 900),
        SummaryError.invalidOutput(raw: "?"),
        StoreError.invalidID("../x"), StoreError.alreadyExists(id: "a"), StoreError.notFound(id: "a"),
        StoreError.unsupportedSchemaVersion(id: "a", found: 9, supported: 1),
        StoreError.corrupt(id: "a", file: .meetingJSON, reason: "bad"), StoreError.idMismatch(folder: "a", file: "b"),
        StoreError.writeFailed(id: "a", file: .notesJSON, reason: "ro"), StoreError.notTextFile(.micAudio),
        StoreError.trashUnavailable(id: "a", reason: "none"), StoreError.rootNotDirectory("/x"),
        StoreError.rootUnreadable(path: "/x", reason: "perm"),
        CalendarError.accessDenied, SearchError.invalidLimit(-1),
        PipelineError.alreadyRunning(id: "a"), PipelineError.invalidRetentionDays(0),
        SettingsError.unreadable(path: "/s.json", reason: "perm"), SettingsError.corrupt(path: "/s.json", reason: "bad"),
        SettingsError.unsupportedSchemaVersion(found: 9, supported: 1), SettingsError.writeFailed(path: "/s.json", reason: "ro"),
        AskError.emptyQuestion, AskError.invalidDuration(-1), AskError.contextTooSmall(contextTokens: 100, needed: 900),
        AskError.invalidOutput(raw: "?"), AskError.noTranscript(id: "a"),
        RecorderTransitionError.invalid(from: .idle, event: .pause),
    ]

    @Test("Guard: every case has a title and a detail, and none is the generic fallback")
    func everyCaseMapped() {
        for e in Self.everyError {
            let m = ErrorMessages.message(for: e)
            #expect(!m.title.isEmpty && !m.detail.isEmpty, "\(e)")
            #expect(m.title != "Something went wrong", "\(e) fell through to the fallback")
        }
    }

    @Test("Permission errors point at System Settings")
    func permissions() {
        #expect(ErrorMessages.message(for: CaptureError.permissionDenied(.microphone)).action == .openMicrophoneSettings)
        #expect(ErrorMessages.message(for: CaptureError.permissionDenied(.systemAudio)).action == .openScreenRecordingSettings)
        #expect(ErrorMessages.message(for: CalendarError.accessDenied).action == .openCalendarSettings)
    }

    @Test("A missing speech model offers the download, never starts it")
    func speechModel() {
        let m = ErrorMessages.message(for: TranscriptionError.modelNotInstalled(localeIdentifier: "en_US"))
        #expect(m.action == .downloadSpeechModel(localeIdentifier: "en_US"))
        #expect(m.detail.contains("English (United States)"))
        #expect(m.action?.title == "Download speech model…")
    }

    @Test("Model errors name the address and the models; an offline server offers to summarise again")
    func model() {
        let off = ErrorMessages.message(for: ChatModelError.serverUnreachable(URL(string: "http://localhost:1234/v1")!))
        #expect(off.title == "Model server offline")
        #expect(off.detail.contains("http://localhost:1234/v1"))
        #expect(off.action == .summarizeAgain)
        let missing = ErrorMessages.message(for: ChatModelError.modelNotFound(requested: "big", available: ["a", "b"]))
        #expect(missing.detail.contains("big") && missing.detail.contains("a, b"))
        let long = ErrorMessages.message(for: ChatModelError.http(status: 500, body: String(repeating: "x", count: 500)))
        #expect(long.detail.count == 201)
        #expect(ErrorMessages.message(for: ChatModelError.http(status: 502, body: " ")).detail == "The server gave no details.")
    }

    @Test("A timeout is not reported as offline; it names the wait and offers to summarise again")
    func timeout() {
        let m = ErrorMessages.message(for: ChatModelError.timedOut(URL(string: "http://localhost:11434/v1")!,
                                                                   seconds: 600))
        #expect(m.title != "Model server offline")
        #expect(m.detail.contains("http://localhost:11434/v1") && m.detail.contains("10 minutes"))
        #expect(m.action == .summarizeAgain)
    }

    @Test("A cut-off answer names the limit and says the model may be repeating itself")
    func cutOff() {
        let m = ErrorMessages.message(for: ChatModelError.answerCutOff(maxTokens: 6666))
        #expect(m.detail.contains("6666") && m.detail.contains("repeating"))
        #expect(m.action == .openSettings)
    }

    @Test("Guard: an unknown error is shown with its own description")
    func unknown() {
        struct Odd: Error, CustomStringConvertible { var description: String { "odd thing" } }
        struct Plain: Error {}
        #expect(ErrorMessages.message(for: Odd()) == UserMessage(title: "Something went wrong", detail: "odd thing"))
        #expect(ErrorMessages.message(for: Plain()).detail.contains("Plain"))
    }

    @Test("Determinism")
    func determinism() {
        for e in Self.everyError { #expect(ErrorMessages.message(for: e) == ErrorMessages.message(for: e)) }
    }
}

@Suite("Settings presentation")
struct SettingsPresentationTests {
    @Test("Default settings have no issues")
    func defaults() {
        #expect(SettingsValidation.issues(AppSettings()).isEmpty)
    }

    @Test("Guard: each bad field is reported under its own field")
    func eachField() {
        var s = AppSettings()
        s.serverPreset = .custom
        s.customBaseURL = URL(string: "ftp://host/v1")
        s.model = " "
        s.contextTokens = 100
        s.meetingsFolder = ""
        s.consentMessage = "\n"
        #expect(SettingsValidation.issues(s).map(\.field) == [.address, .model, .contextTokens, .meetingsFolder, .consentMessage])
        s.customBaseURL = nil
        #expect(SettingsValidation.issues(s).first?.field == .address)
    }

    @Test("Custom address checks")
    func address() {
        #expect(SettingsValidation.addressProblem("http://localhost:1234/v1") == nil)
        #expect(SettingsValidation.addressProblem("https://box.local/api/v1/") == nil)
        #expect(SettingsValidation.addressProblem("http://localhost:1234") != nil)
        #expect(SettingsValidation.addressProblem("localhost:1234/v1") != nil)
        #expect(SettingsValidation.addressProblem("") != nil)
    }

    @Test("Context range bounds", arguments: [(1023, false), (1024, true), (1_000_000, true), (1_000_001, false)])
    func context(n: Int, ok: Bool) {
        var s = AppSettings()
        s.contextTokens = n
        #expect(SettingsValidation.issues(s).isEmpty == ok)
    }

    @Test("Guard: a load failure warns that the file is untouched until a change")
    func loadWarning() {
        #expect(SettingsValidation.loadWarning(nil) == nil)
        let w = SettingsValidation.loadWarning(SettingsError.corrupt(path: "/s.json", reason: "bad"))
        #expect(w?.contains("not changed until you edit") == true)
    }

    @Test("Guard: no server address says where to set one, rather than failing silently")
    func noServerAddress() {
        let m = ErrorMessages.noServerAddress
        #expect(m.title == "No model server address")
        #expect(m.detail.contains("Settings") && m.detail.contains("/v1"))
    }

    @Test("A settings file from a newer Matu is named as such, not as corrupt")
    func newerSettings() {
        let m = ErrorMessages.message(for: SettingsError.unsupportedSchemaVersion(found: 9, supported: 1))
        #expect(m.title == "Settings are from a newer version of Matu")
        #expect(m.detail.contains("9") && m.detail.contains("1"))
    }

    @Test("Model availability from a probe")
    func availability() {
        #expect(ModelAvailability.of(saved: "a", probe: nil) == .unknown)
        #expect(ModelAvailability.of(saved: "a", probe: .reachable(models: ["a"])) == .available)
        #expect(ModelAvailability.of(saved: "", probe: .reachable(models: ["a"])) == .noneSaved(available: ["a"]))
        if case .unreachable = ModelAvailability.of(saved: "a", probe: .otherError("x")) {} else { Issue.record("not unreachable") }
        if case .unreachable(let why) = ModelAvailability.of(saved: "a", probe: .failed(.serverUnreachable(URL(string: "http://h/v1")!))) {
            #expect(why.contains("http://h/v1"))
        } else { Issue.record("not unreachable") }
        #expect(ModelAvailability.available.message == nil)
    }

    @Test("Guard: a saved model the server lacks is reported, never replaced")
    func missingModel() {
        let a = ModelAvailability.of(saved: "google/gemma-4-26b-a4b", probe: .reachable(models: ["google/gemma-4-e4b"]))
        #expect(a == .missing(saved: "google/gemma-4-26b-a4b", available: ["google/gemma-4-e4b"]))
        #expect(a.message?.contains("“google/gemma-4-26b-a4b” is not on this server") == true)
    }

    @Test("Keep audio options round-trip; an unoffered value is not rewritten")
    func keepAudio() {
        for o in KeepAudioOption.allCases { #expect(KeepAudioOption.from(days: o.days) == o) }
        #expect(KeepAudioOption.from(days: nil) == .forever)
        #expect(KeepAudioOption.from(days: 12) == nil)
        #expect(KeepAudioOption.days30.label == "30 days, then delete audio")
    }

    @Test("Speech model text offers download only when supported but missing")
    func speech() {
        #expect(SpeechModelState.allCases.filter { SpeechModelText.status($0, language: "English").offerDownload } == [.supported])
        #expect(SpeechModelText.status(.installed, language: "English").text == "English · on this Mac")
    }

    @Test("MCP snippet and command quote the path")
    func mcp() throws {
        let path = "/Applications/Matu.app/Contents/MacOS/matu-mcp"
        let json = MCPConfig.json(executablePath: path)
        let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: [String: String]]]
        #expect(obj?["mcpServers"]?["matu"]?["command"] == path)
        #expect(MCPConfig.setupCommand(executablePath: path) == "claude mcp add matu -- '\(path)'")
        let odd = #"/tmp/a "b"\c's"#
        let oddObj = try JSONSerialization.jsonObject(with: Data(MCPConfig.json(executablePath: odd).utf8)) as? [String: [String: [String: String]]]
        #expect(oddObj?["mcpServers"]?["matu"]?["command"] == odd)
        #expect(MCPConfig.setupCommand(executablePath: "/a'b") == #"claude mcp add matu -- '/a'\''b'"#)
    }

    @Test("Calendar card lines")
    func card() {
        let e = CalendarEvent(id: "e", title: "Advisor sync", start: P.now.addingTimeInterval(90),
                              end: P.now.addingTimeInterval(3600), attendees: ["Advisor"],
                              meetingURL: URL(string: "https://uni.zoom.us/j/1"))
        let l = CalendarCardText.lines(e, now: P.now, timeZone: P.utc)
        #expect(l.heading == "From your calendar · starts in 2 min")
        #expect(l.detail == "15:01 · Zoom · with Advisor")
        let bare = CalendarEvent(id: "e", title: "x", start: P.now, end: P.now)
        #expect(CalendarCardText.lines(bare, now: P.now, timeZone: P.utc).detail == "15:00")
        #expect(CalendarCardText.service(of: URL(string: "https://notzoom.us/x")!) == nil)
    }

    @Test("Determinism")
    func determinism() {
        var s = AppSettings()
        s.contextTokens = 5
        #expect(SettingsValidation.issues(s) == SettingsValidation.issues(s))
    }
}
