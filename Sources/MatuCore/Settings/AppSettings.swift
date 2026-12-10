import Foundation

/// Everything on the Settings screen. Stored as JSON in
/// `~/Library/Application Support/Matu/settings.json` by ``SettingsStore``.
///
/// Decoding is tolerant of age and strict about damage: a key the file does
/// not have takes its default (so adding a field never breaks an older file),
/// a key this version does not know is ignored, and a known key holding the
/// wrong type is an error (the user's setting is never silently reset).
public struct AppSettings: Codable, Hashable, Sendable {
    // Model server
    /// Ollama, because it runs in the background with no window open.
    public var serverPreset: ModelServerPreset = .ollama
    /// Used only when `serverPreset == .custom`. Ends in `/v1`.
    public var customBaseURL: URL?
    /// Gemma 4 26B A4B, as an Ollama model whose own context is 32,000
    /// (`PARAMETER num_ctx 32000`; docs/usage.md shows how to make it).
    public var model: String = "gemma4:26b-a4b-32k"
    /// The model's context, in tokens. 32,000 because a reasoning model needs
    /// room to think before it answers: at 8,000, Gemma 4 26B spent 2,973
    /// tokens reasoning on 2026-12-02, filled the window and gave no answer.
    /// LM Studio's log put 32,000 at about half a gigabyte more than 8,000.
    public var contextTokens: Int = 32_000

    // Transcription
    /// The transcription language, as a locale identifier such as `en_US`.
    public var localeIdentifier: String = "en_US"

    // Summaries
    /// The `SummaryTemplate.id` used when a meeting has none of its own.
    public var defaultTemplateID: String = "general"

    /// When summaries are written after transcription: right away, when the
    /// Mac is idle, after a time or between two times, and only once the
    /// model fits in free memory.
    public var summarySchedule = SummarySchedule()
    /// How hard Matu's own work (transcribing, finding voices) runs: on the
    /// efficiency cores, at full speed, or gentle until the Mac is idle.
    public var processingPace = ProcessingPace()

    // Recording
    /// Folder holding one subfolder per meeting (plain files).
    public var meetingsFolder: String = "~/Meetings"
    /// Open the notepad when a recording starts.
    public var showNotepadWhenRecording: Bool = true
    /// Read macOS Calendar to match a recording to its event.
    public var useCalendar: Bool = true
    /// Light, dark, or whatever macOS is set to. Light by default.
    public var theme: ThemeChoice = .light
    /// Show a notification asking to record when a call app or browser starts
    /// using the microphone while Matu is idle.
    public var askToRecordCalls: Bool = true
    /// Import recordings dropped in `inboxFolder`.
    public var watchInbox: Bool = true
    /// The inbox folder. In iCloud Drive by default, so a phone can save to it.
    public var inboxFolder: String = "~/Library/Mobile Documents/com~apple~CloudDocs/Matu Inbox"
    /// The consent message, with `{names}` and `{app}` placeholders.
    public var consentMessage: String = ConsentMessage.defaultText
    /// Delete audio files (not transcripts or summaries) after this many days.
    /// `nil` keeps audio for ever.
    public var keepAudioDays: Int?

    // People
    /// Split recordings into voices and suggest who spoke. Off
    /// until the user turns it on; the toggle stays disabled until the voice
    /// models are on disk, and the app never downloads them by itself.
    public var recogniseVoices: Bool = false
    /// After a recording stops, ask who was there before transcribing, so
    /// the voice count and the names in the summary are right. On by default.
    public var askWhoWasHere: Bool = true

    /// The defaults, as a first launch shows them.
    public init() {}

    /// The server address to use, or `nil` for `.custom` with no URL set.
    public var baseURL: URL? {
        serverPreset == .custom ? customBaseURL : serverPreset.defaultBaseURL
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case serverPreset, customBaseURL, model, contextTokens
        case localeIdentifier
        case defaultTemplateID, summarySchedule, processingPace
        case meetingsFolder, showNotepadWhenRecording, askToRecordCalls, watchInbox, inboxFolder, theme, useCalendar, consentMessage, keepAudioDays
        case recogniseVoices, askWhoWasHere
    }

    /// Decodes settings, giving every missing key its default.
    ///
    /// - Parameter decoder: The decoder.
    /// - Throws: `DecodingError` when a present key has the wrong type, or the
    ///   top level is not an object. ``SettingsStore/load()`` reports these as
    ///   ``SettingsError/corrupt(path:reason:)``.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        serverPreset = try c.decodeIfPresent(ModelServerPreset.self, forKey: .serverPreset) ?? d.serverPreset
        customBaseURL = try c.decodeIfPresent(URL.self, forKey: .customBaseURL) ?? d.customBaseURL
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        contextTokens = try c.decodeIfPresent(Int.self, forKey: .contextTokens) ?? d.contextTokens
        localeIdentifier = try c.decodeIfPresent(String.self, forKey: .localeIdentifier) ?? d.localeIdentifier
        defaultTemplateID = try c.decodeIfPresent(String.self, forKey: .defaultTemplateID) ?? d.defaultTemplateID
        summarySchedule = try c.decodeIfPresent(SummarySchedule.self, forKey: .summarySchedule) ?? d.summarySchedule
        processingPace = try c.decodeIfPresent(ProcessingPace.self, forKey: .processingPace) ?? d.processingPace
        meetingsFolder = try c.decodeIfPresent(String.self, forKey: .meetingsFolder) ?? d.meetingsFolder
        showNotepadWhenRecording = try c.decodeIfPresent(Bool.self, forKey: .showNotepadWhenRecording)
            ?? d.showNotepadWhenRecording
        askToRecordCalls = try c.decodeIfPresent(Bool.self, forKey: .askToRecordCalls) ?? d.askToRecordCalls
        theme = try c.decodeIfPresent(ThemeChoice.self, forKey: .theme) ?? d.theme
        watchInbox = try c.decodeIfPresent(Bool.self, forKey: .watchInbox) ?? d.watchInbox
        inboxFolder = try c.decodeIfPresent(String.self, forKey: .inboxFolder) ?? d.inboxFolder
        useCalendar = try c.decodeIfPresent(Bool.self, forKey: .useCalendar) ?? d.useCalendar
        consentMessage = try c.decodeIfPresent(String.self, forKey: .consentMessage) ?? d.consentMessage
        keepAudioDays = try c.decodeIfPresent(Int.self, forKey: .keepAudioDays) ?? d.keepAudioDays
        recogniseVoices = try c.decodeIfPresent(Bool.self, forKey: .recogniseVoices) ?? d.recogniseVoices
        askWhoWasHere = try c.decodeIfPresent(Bool.self, forKey: .askWhoWasHere) ?? d.askWhoWasHere
    }

    /// Encodes every field plus `schemaVersion` (``SettingsStore/schemaVersion``).
    /// `nil` optionals are written as `null` so the file lists every setting.
    ///
    /// - Parameter encoder: The encoder.
    /// - Throws: Any error from the encoder.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(SettingsStore.schemaVersion, forKey: .schemaVersion)
        try c.encode(serverPreset, forKey: .serverPreset)
        try c.encode(customBaseURL, forKey: .customBaseURL)
        try c.encode(model, forKey: .model)
        try c.encode(contextTokens, forKey: .contextTokens)
        try c.encode(localeIdentifier, forKey: .localeIdentifier)
        try c.encode(defaultTemplateID, forKey: .defaultTemplateID)
        try c.encode(summarySchedule, forKey: .summarySchedule)
        try c.encode(processingPace, forKey: .processingPace)
        try c.encode(meetingsFolder, forKey: .meetingsFolder)
        try c.encode(showNotepadWhenRecording, forKey: .showNotepadWhenRecording)
        try c.encode(askToRecordCalls, forKey: .askToRecordCalls)
        try c.encode(theme, forKey: .theme)
        try c.encode(watchInbox, forKey: .watchInbox)
        try c.encode(inboxFolder, forKey: .inboxFolder)
        try c.encode(useCalendar, forKey: .useCalendar)
        try c.encode(consentMessage, forKey: .consentMessage)
        try c.encode(keepAudioDays, forKey: .keepAudioDays)
        try c.encode(recogniseVoices, forKey: .recogniseVoices)
        try c.encode(askWhoWasHere, forKey: .askWhoWasHere)
    }
}

/// The theme the user picked in Settings.
public enum ThemeChoice: String, Codable, CaseIterable, Hashable, Sendable {
    case light, dark
    /// Follow macOS's light or dark setting.
    case system

    /// The appearance every window is forced into, or `nil` to follow macOS.
    public var forcedAppearance: Appearance? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

extension AppSettings {
    /// `meetingsFolder` with `~` expanded.
    public var meetingsFolderURL: URL {
        URL(fileURLWithPath: (meetingsFolder as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// `inboxFolder` with `~` expanded.
    public var inboxFolderURL: URL {
        URL(fileURLWithPath: (inboxFolder as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// The smallest context window the Settings screen accepts, in tokens.
    /// Below this the summary prompt alone does not fit.
    public static let minimumContextTokens = 512

    /// What the pipeline needs from these settings for one run.
    public var pipelineSettings: PipelineSettings {
        PipelineSettings(model: model, contextTokens: contextTokens,
                         localeIdentifier: localeIdentifier, defaultTemplateID: defaultTemplateID)
    }

    /// Problems to show on the Settings screen, one sentence each, in a fixed
    /// order: context size, server address, audio retention, model. Empty
    /// when the settings can be used.
    ///
    /// - Returns: The problems; `[]` when there are none.
    public func validationProblems() -> [String] {
        var problems: [String] = []
        if contextTokens < Self.minimumContextTokens {
            problems.append("Context size must be at least \(Self.minimumContextTokens) tokens (it is \(contextTokens)).")
        }
        if serverPreset == .custom {
            if let url = customBaseURL {
                let scheme = url.scheme?.lowercased()
                if scheme != "http" && scheme != "https" || url.host == nil {
                    problems.append("The server address \(url.absoluteString) must start with http:// or https://.")
                }
            } else {
                problems.append("Enter a server address for the custom server, ending in /v1.")
            }
        }
        if let days = keepAudioDays, days <= 0 {
            problems.append("Keep audio for at least 1 day, or choose to keep it for ever (it is \(days)).")
        }
        if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append("Choose a model to summarise with.")
        }
        return problems
    }
}

/// Why settings could not be loaded or saved. Nothing falls back to defaults
/// behind the user's back.
public enum SettingsError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file exists but could not be read.
    case unreadable(path: String, reason: String)
    /// The file was read but is not valid settings JSON. It is left untouched.
    case corrupt(path: String, reason: String)
    /// The file was written by a newer version of Matu.
    case unsupportedSchemaVersion(found: Int, supported: Int)
    /// Writing failed; the previous file, if any, is unchanged.
    case writeFailed(path: String, reason: String)

    /// A sentence for the user saying what went wrong.
    public var description: String {
        switch self {
        case .unreadable(let path, let reason):
            return "The settings file \(path) could not be read: \(reason)"
        case .corrupt(let path, let reason):
            return "The settings file \(path) is damaged (\(reason)). It was left as it is; fix or remove it to start from the defaults."
        case .unsupportedSchemaVersion(let found, let supported):
            return "The settings file uses version \(found), newer than this app supports (\(supported)). Update Matu."
        case .writeFailed(let path, let reason):
            return "Could not save the settings to \(path): \(reason). The previous settings are unchanged."
        }
    }
}

/// Reads and writes `settings.json`.
///
/// ```swift
/// let store = SettingsStore()
/// var settings = try store.load()      // defaults if there is no file yet
/// settings.contextTokens = 16_000
/// if settings.validationProblems().isEmpty { try store.save(settings) }
/// ```
public struct SettingsStore: Sendable {
    /// The file format version this code writes and the newest it reads.
    public static let schemaVersion = 1

    /// Where `settings.json` is read and written.
    public let fileURL: URL

    /// - Parameter fileURL: Where `settings.json` lives. Tests pass a
    ///   temporary path.
    public init(fileURL: URL = SettingsStore.defaultURL) { self.fileURL = fileURL }

    /// `~/Library/Application Support/Matu/settings.json`.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Matu/settings.json")
    }

    /// Loads the settings.
    ///
    /// - Returns: The stored settings; `AppSettings()` when there is no file.
    ///   Missing keys take their defaults and unknown keys are ignored.
    /// - Throws: ``SettingsError/unreadable(path:reason:)``,
    ///   ``SettingsError/corrupt(path:reason:)`` (not JSON, or a known key
    ///   of the wrong type), ``SettingsError/unsupportedSchemaVersion(found:supported:)``.
    ///   The file is never changed by a failed load.
    public func load() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return AppSettings() }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw SettingsError.unreadable(path: fileURL.path, reason: error.localizedDescription)
        }
        let decoder = JSONDecoder()
        let header: Header
        do {
            header = try decoder.decode(Header.self, from: data)
        } catch {
            throw SettingsError.corrupt(path: fileURL.path, reason: Self.describe(error))
        }
        if let version = header.schemaVersion {
            if version > Self.schemaVersion {
                throw SettingsError.unsupportedSchemaVersion(found: version, supported: Self.schemaVersion)
            }
            if version < 1 {
                throw SettingsError.corrupt(path: fileURL.path, reason: "schemaVersion \(version) is not valid")
            }
        }
        do {
            return try decoder.decode(AppSettings.self, from: data)
        } catch {
            throw SettingsError.corrupt(path: fileURL.path, reason: Self.describe(error))
        }
    }

    /// Saves the settings atomically (a temporary file renamed over the old
    /// one), creating the folder if needed. Keys are sorted, so the same
    /// settings always give the same bytes.
    ///
    /// - Parameter settings: The settings to store. They are not validated
    ///   here; the Settings screen checks ``AppSettings/validationProblems()``.
    /// - Throws: ``SettingsError/writeFailed(path:reason:)``.
    public func save(_ settings: AppSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(settings)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw SettingsError.writeFailed(path: fileURL.path, reason: error.localizedDescription)
        }
    }

    /// Only the version, decoded first so a newer file fails on its version
    /// and not on whatever field it added.
    private struct Header: Decodable {
        var schemaVersion: Int?
    }

    private static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        switch decoding {
        case .dataCorrupted(let c), .keyNotFound(_, let c), .typeMismatch(_, let c), .valueNotFound(_, let c):
            let path = c.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? c.debugDescription : "\(path): \(c.debugDescription)"
        @unknown default:
            return String(describing: error)
        }
    }
}
