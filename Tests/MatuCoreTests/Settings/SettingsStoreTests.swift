import Foundation
import Testing
@testable import MatuCore

private func settingsFile(_ root: TempRoot) -> URL {
    root.url.appendingPathComponent("Application Support/Matu/settings.json")
}

private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

private func customised() -> AppSettings {
    var s = AppSettings()
    s.serverPreset = .custom
    s.customBaseURL = URL(string: "http://192.168.1.20:8080/v1")
    s.model = "google/gemma-4-31b"
    s.contextTokens = 32_000
    s.localeIdentifier = "en_GB"
    s.defaultTemplateID = "one-to-one"
    s.meetingsFolder = "~/Research/Meetings"
    s.showNotepadWhenRecording = false
    s.useCalendar = false
    s.consentMessage = "Recording with {app}, ok {names}?"
    s.keepAudioDays = 30
    s.recogniseVoices = true
    s.summarySchedule.when = .betweenTimes
    s.summarySchedule.startMinute = 22 * 60
    s.summarySchedule.endMinute = 7 * 60
    s.summarySchedule.waitForMemory = false
    s.processingPace.mode = .gentle
    s.processingPace.idleMinutes = 15
    return s
}

@Suite("Settings: SettingsStore")
struct SettingsStoreTests {
    @Test("A missing file loads as the defaults and creates nothing")
    func missingFileGivesDefaults() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        #expect(try store.load() == AppSettings())
        #expect(!FileManager.default.fileExists(atPath: settingsFile(root).path))
    }

    @Test("Save then load round-trips every field")
    func roundTrip() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(customised())
        #expect(try store.load() == customised())
    }

    @Test("Save creates the folder and writes sorted keys with a schemaVersion")
    func saveFormat() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(customised())
        let text = try String(contentsOf: settingsFile(root), encoding: .utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == SettingsStore.schemaVersion)
        #expect(json["customBaseURL"] as? String == "http://192.168.1.20:8080/v1")
        // Keys appear in sorted order in the file, at each level of nesting
        // (the top level, and the processing pace and summary schedule).
        func keys(indent: Int) -> [String] {
            text.split(separator: "\n").compactMap { line -> String? in
                let lead = line.prefix { $0 == " " }.count
                let t = line.trimmingCharacters(in: .whitespaces)
                guard lead == indent, t.hasPrefix("\""), let end = t.dropFirst().firstIndex(of: "\"") else { return nil }
                return String(t[t.index(after: t.startIndex)..<end])
            }
        }
        let top = keys(indent: 2)
        #expect(top == top.sorted())
        #expect(top.contains("keepAudioDays"))
        #expect(top.contains("summarySchedule"))
        #expect(top.contains("processingPace"))
        // Each nested object on its own: a run of lines at indent 4.
        var objects: [[String]] = []
        var inside = false
        for line in text.split(separator: "\n") {
            let lead = line.prefix { $0 == " " }.count
            let t = line.trimmingCharacters(in: .whitespaces)
            if lead == 2, t.hasSuffix("{") { objects.append([]); inside = true; continue }
            if lead == 2 { inside = false }
            if inside, lead == 4, t.hasPrefix("\""), let end = t.dropFirst().firstIndex(of: "\"") {
                objects[objects.count - 1].append(String(t[t.index(after: t.startIndex)..<end]))
            }
        }
        #expect(objects.count == 2)
        for o in objects { #expect(o == o.sorted()) }
        #expect(objects.flatMap { $0 }.contains("startMinute"))
        #expect(objects.flatMap { $0 }.contains("mode"))
    }

    @Test("Determinism: saving the same settings twice gives byte-identical files")
    func determinism() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(customised())
        let first = try Data(contentsOf: settingsFile(root))
        try store.save(try store.load())
        #expect(try Data(contentsOf: settingsFile(root)) == first)
    }

    @Test("Missing keys get their defaults, so an old file never breaks")
    func missingKeysDefault() throws {
        let root = try TempRoot()
        try write(#"{"model": "google/gemma-4-31b"}"#, to: settingsFile(root))
        var expected = AppSettings()
        expected.model = "google/gemma-4-31b"
        #expect(try SettingsStore(fileURL: settingsFile(root)).load() == expected)
    }

    /// On 2026-12-02 Gemma 4 26B spent 2,973 tokens reasoning on a 5,216-token
    /// part at an 8,000-token context, filled the window and gave no answer.
    @Test("The default context is 32,000 and leaves at least three times that reasoning for the reply")
    func contextDefaultLeavesRoomToReason() throws {
        let context = AppSettings().contextTokens
        #expect(context == 32_000)
        let usable = Summarizer.usableContext(context)
        let largestPrompt = usable - Summarizer.responseReserve(usable)
        #expect(context - largestPrompt >= 3 * 2_973)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "useCalendar": true}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().contextTokens == 32_000)
    }

    /// Ollama runs in the background, so no window has to stay open.
    @Test("The default server is Ollama with Gemma 4 26B at a 32,000 context; a saved choice is kept")
    func serverDefaultsToOllama() throws {
        let s = AppSettings()
        #expect(s.serverPreset == .ollama)
        #expect(s.baseURL == URL(string: "http://localhost:11434/v1"))
        #expect(s.model == "gemma4:26b-a4b-32k")
        // The Ollama model's own context (PARAMETER num_ctx) matches the setting.
        #expect(s.contextTokens == 32_000)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "serverPreset": "lmStudio", "model": "google/gemma-4-26b-a4b"}"#,
                  to: settingsFile(root))
        let saved = try SettingsStore(fileURL: settingsFile(root)).load()
        #expect(saved.serverPreset == .lmStudio)
        #expect(saved.model == "google/gemma-4-26b-a4b")
    }

    @Test("Recognising voices is off until the user turns it on, and an older file keeps it off")
    func recogniseVoicesDefaultsOff() throws {
        #expect(AppSettings().recogniseVoices == false)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "useCalendar": true}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().recogniseVoices == false)
    }

    @Test("Asking who was here after a recording is on by default, an older file gets it, and off round-trips")
    func askWhoWasHereDefault() throws {
        #expect(AppSettings().askWhoWasHere == true)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "useCalendar": true}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().askWhoWasHere == true)
        var s = AppSettings()
        s.askWhoWasHere = false
        try SettingsStore(fileURL: settingsFile(root)).save(s)
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().askWhoWasHere == false)
    }

    @Test("Summaries start right away but wait for free memory by default, and an older file gets that")
    func summaryScheduleDefault() throws {
        #expect(AppSettings().summarySchedule == SummarySchedule())
        #expect(AppSettings().summarySchedule.when == .rightAway)
        #expect(AppSettings().summarySchedule.waitForMemory)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "useCalendar": true}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().summarySchedule == SummarySchedule())
    }

    @Test("Unknown keys are ignored")
    func unknownKeysIgnored() throws {
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "contextTokens": 16000, "futureFeature": {"x": 1}}"#, to: settingsFile(root))
        var expected = AppSettings()
        expected.contextTokens = 16000
        #expect(try SettingsStore(fileURL: settingsFile(root)).load() == expected)
    }

    @Test("An explicit null for keepAudioDays means keep for ever")
    func nullKeepAudio() throws {
        let root = try TempRoot()
        try write(#"{"keepAudioDays": null}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().keepAudioDays == nil)
    }

    @Test("Guard: a corrupt file throws and is left untouched (settings are never silently reset)")
    func corruptFileThrows() throws {
        let root = try TempRoot()
        try write("{ not json", to: settingsFile(root))
        let store = SettingsStore(fileURL: settingsFile(root))
        #expect {
            try store.load()
        } throws: { error in
            guard case SettingsError.corrupt(let path, _) = error else { return false }
            return path == settingsFile(root).path
        }
        #expect(try String(contentsOf: settingsFile(root), encoding: .utf8) == "{ not json")
    }

    @Test("Guard: a known key with the wrong type throws rather than resetting it",
          arguments: [#"{"contextTokens": "lots"}"#, #"{"serverPreset": "openai"}"#, #"{"recogniseVoices": "yes"}"#,
                     #"{"summarySchedule": {"when": "sometime"}}"#, #"{"summarySchedule": {"startMinute": 1500}}"#,
                     #"{"processingPace": {"mode": "fast"}}"#,
                     #"[1, 2]"#])
    func wrongTypeThrows(text: String) throws {
        let root = try TempRoot()
        try write(text, to: settingsFile(root))
        #expect {
            try SettingsStore(fileURL: settingsFile(root)).load()
        } throws: { error in
            if case SettingsError.corrupt = error { return true }
            return false
        }
    }

    @Test("Guard: a file from a newer app version throws unsupportedSchemaVersion")
    func newerSchemaThrows() throws {
        let root = try TempRoot()
        try write(#"{"schemaVersion": 99, "model": "x"}"#, to: settingsFile(root))
        #expect(throws: SettingsError.unsupportedSchemaVersion(found: 99, supported: SettingsStore.schemaVersion)) {
            try SettingsStore(fileURL: settingsFile(root)).load()
        }
    }

    @Test("Guard: a file that cannot be read (a folder in its place) throws unreadable")
    func unreadableThrows() throws {
        let root = try TempRoot()
        try FileManager.default.createDirectory(at: settingsFile(root), withIntermediateDirectories: true)
        #expect {
            try SettingsStore(fileURL: settingsFile(root)).load()
        } throws: { error in
            if case SettingsError.unreadable = error { return true }
            return false
        }
    }

    @Test("Guard: a failed save throws writeFailed and leaves the old file intact")
    func saveFailureThrows() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(AppSettings())
        let before = try Data(contentsOf: settingsFile(root))
        let folder = settingsFile(root).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        #expect {
            try store.save(customised())
        } throws: { error in
            if case SettingsError.writeFailed = error { return true }
            return false
        }
        #expect(try Data(contentsOf: settingsFile(root)) == before)
    }

    @Test("Functional: settings saved by the Settings screen drive the pipeline's settings")
    func functionalPipelineSettings() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(customised())
        let loaded = try store.load()
        #expect(loaded.validationProblems().isEmpty)
        #expect(loaded.pipelineSettings == PipelineSettings(model: "google/gemma-4-31b", contextTokens: 32_000,
                                                            localeIdentifier: "en_GB", defaultTemplateID: "one-to-one"))
        #expect(loaded.baseURL == URL(string: "http://192.168.1.20:8080/v1"))
    }
}

@Suite("Settings: validation")
struct AppSettingsValidationTests {
    @Test("The defaults are valid")
    func defaultsValid() {
        #expect(AppSettings().validationProblems() == [])
    }

    @Test("Context below 512 tokens is a problem; 512 is fine")
    func contextTokens() {
        var s = AppSettings()
        s.contextTokens = 511
        #expect(s.validationProblems().count == 1)
        #expect(s.validationProblems().first?.contains("512") == true)
        s.contextTokens = 512
        #expect(s.validationProblems().isEmpty)
    }

    @Test("A custom server with no address is a problem")
    func customWithoutURL() {
        var s = AppSettings()
        s.serverPreset = .custom
        #expect(s.validationProblems().count == 1)
        #expect(s.validationProblems().first?.contains("address") == true)
    }

    @Test("A server address that is not http or https is a problem",
          arguments: ["ftp://localhost/v1", "file:///tmp/v1", "localhost:1234/v1"])
    func nonHTTPURL(text: String) {
        var s = AppSettings()
        s.serverPreset = .custom
        s.customBaseURL = URL(string: text)
        #expect(s.validationProblems().count == 1)
        #expect(s.validationProblems().first?.contains("http") == true)
    }

    @Test("A custom address on a preset other than custom is ignored, as baseURL ignores it")
    func customURLIgnoredForPreset() {
        var s = AppSettings()
        s.customBaseURL = URL(string: "ftp://x")
        #expect(s.validationProblems().isEmpty)
    }

    @Test("keepAudioDays of zero or less is a problem; nil (for ever) and 1 are fine", arguments: [0, -3])
    func keepAudioDays(days: Int) {
        var s = AppSettings()
        s.keepAudioDays = days
        #expect(s.validationProblems().count == 1)
        s.keepAudioDays = 1
        #expect(s.validationProblems().isEmpty)
        s.keepAudioDays = nil
        #expect(s.validationProblems().isEmpty)
    }

    @Test("An empty or blank model is a problem", arguments: ["", "   "])
    func emptyModel(model: String) {
        var s = AppSettings()
        s.model = model
        #expect(s.validationProblems().count == 1)
        #expect(s.validationProblems().first?.contains("model") == true)
    }

    @Test("Several problems are all reported, in a fixed order")
    func severalProblems() {
        var s = AppSettings()
        s.contextTokens = 100
        s.serverPreset = .custom
        s.keepAudioDays = 0
        s.model = ""
        let problems = s.validationProblems()
        #expect(problems.count == 4)
        #expect(problems == s.validationProblems())
    }
}

@Suite("Settings: asking to record calls")
struct AskToRecordCallsSettingTests {
    @Test("Asking to record when a call starts is on by default, and an older file turns it on")
    func defaultsOn() throws {
        #expect(AppSettings().askToRecordCalls == true)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "useCalendar": true}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().askToRecordCalls == true)
    }

    @Test("Turning it off survives a save and load")
    func roundTrip() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        var s = AppSettings()
        s.askToRecordCalls = false
        try store.save(s)
        #expect(try store.load().askToRecordCalls == false)
    }
}

@Suite("Settings: theme")
struct ThemeSettingTests {
    @Test("The theme is light by default, and an older file opens light")
    func defaultsLight() throws {
        #expect(AppSettings().theme == .light)
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "useCalendar": true}"#, to: settingsFile(root))
        #expect(try SettingsStore(fileURL: settingsFile(root)).load().theme == .light)
    }

    @Test("Each choice survives a save and load", arguments: ThemeChoice.allCases)
    func roundTrip(choice: ThemeChoice) throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        var s = AppSettings()
        s.theme = choice
        try store.save(s)
        #expect(try store.load().theme == choice)
    }

    @Test("Light and dark force that appearance; Match system forces none")
    func forcedAppearance() {
        #expect(ThemeChoice.light.forcedAppearance == .light)
        #expect(ThemeChoice.dark.forcedAppearance == .dark)
        #expect(ThemeChoice.system.forcedAppearance == nil)
        #expect(ThemeChoice.allCases == [.light, .dark, .system])
    }

    @Test("Guard: an unknown theme is a corrupt file, never silently reset")
    func guardUnknownTheme() throws {
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1, "theme": "sepia"}"#, to: settingsFile(root))
        #expect {
            try SettingsStore(fileURL: settingsFile(root)).load()
        } throws: { error in
            guard case SettingsError.corrupt = error else { return false }
            return true
        }
    }

    @Test("Determinism: the same theme saves to byte-identical files")
    func determinism() throws {
        var s = AppSettings()
        s.theme = .dark
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(s)
        let a = try Data(contentsOf: settingsFile(root))
        try store.save(s)
        #expect(a == (try Data(contentsOf: settingsFile(root))))
    }
}

@Suite("Settings: the inbox folder")
struct InboxSettingTests {
    @Test("Watching is on by default, in iCloud Drive, and an older file turns it on")
    func defaults() throws {
        let s = AppSettings()
        #expect(s.watchInbox)
        #expect(s.inboxFolder == "~/Library/Mobile Documents/com~apple~CloudDocs/Matu Inbox")
        let root = try TempRoot()
        try write(#"{"schemaVersion": 1}"#, to: settingsFile(root))
        let loaded = try SettingsStore(fileURL: settingsFile(root)).load()
        #expect(loaded.watchInbox && loaded.inboxFolder == s.inboxFolder)
    }

    @Test func roundTrip() throws {
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        var s = AppSettings()
        s.watchInbox = false
        s.inboxFolder = "~/Desktop/Phone"
        try store.save(s)
        let back = try store.load()
        #expect(!back.watchInbox && back.inboxFolder == "~/Desktop/Phone")
    }

    @Test("Determinism: the same inbox settings save to byte-identical files")
    func determinism() throws {
        var s = AppSettings()
        s.inboxFolder = "~/Desktop/Phone"
        let root = try TempRoot()
        let store = SettingsStore(fileURL: settingsFile(root))
        try store.save(s)
        let a = try Data(contentsOf: settingsFile(root))
        try store.save(s)
        #expect(a == (try Data(contentsOf: settingsFile(root))))
    }

    @Test("Guard: a blank inbox folder is reported while watching is on")
    func guardBlank() {
        var s = AppSettings()
        s.inboxFolder = "  "
        #expect(SettingsValidation.issues(s).contains { $0.field == .inboxFolder })
        s.watchInbox = false
        #expect(!SettingsValidation.issues(s).contains { $0.field == .inboxFolder })
    }
}
