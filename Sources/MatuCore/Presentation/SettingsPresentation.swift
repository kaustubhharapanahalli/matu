import Foundation

/// One problem with a Settings field, shown under it.
public struct FieldIssue: Hashable, Sendable {
    /// The Settings fields that can have a problem.
    public enum Field: String, Hashable, Sendable {
        case address, model, contextTokens, meetingsFolder, inboxFolder, consentMessage
    }

    /// The field the problem is shown under.
    public var field: Field
    /// What is wrong, in one sentence.
    public var message: String

    /// Creates an issue; every parameter sets the property of the same name.
    public init(field: Field, message: String) {
        self.field = field
        self.message = message
    }
}

/// Checks the Settings form and says what is wrong, field by field.
public enum SettingsValidation {
    /// The context lengths the form accepts, in tokens.
    public static let contextRange = 1024...1_000_000

    /// Every issue in `settings`, in form order. Empty when all is well.
    /// - Parameter settings: The settings as edited.
    /// - Returns: The issues.
    public static func issues(_ settings: AppSettings) -> [FieldIssue] {
        var out: [FieldIssue] = []
        if settings.serverPreset == .custom,
           let why = addressProblem(settings.customBaseURL?.absoluteString ?? "") {
            out.append(FieldIssue(field: .address, message: why))
        }
        if settings.model.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append(FieldIssue(field: .model, message: "Pick a model. Matu never chooses one for you."))
        }
        if !contextRange.contains(settings.contextTokens) {
            out.append(FieldIssue(field: .contextTokens,
                                  message: "Use a context length from 1,024 to 1,000,000 tokens, as the model allows."))
        }
        if settings.meetingsFolder.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append(FieldIssue(field: .meetingsFolder, message: "Choose a folder for meetings."))
        }
        if settings.watchInbox, settings.inboxFolder.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append(FieldIssue(field: .inboxFolder, message: "Choose an inbox folder, or stop watching one."))
        }
        if settings.consentMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append(FieldIssue(field: .consentMessage,
                                  message: "The consent message is empty, so “Copy consent message” would copy nothing."))
        }
        return out
    }

    /// Why a custom server address is not usable, or `nil` when it is.
    /// - Parameter address: The typed address.
    /// - Returns: A message for a non-http(s) address, one without a host,
    ///   or one not ending in `/v1` (the OpenAI-compatible root).
    public static func addressProblem(_ address: String) -> String? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else {
            return "Enter an address like http://localhost:1234/v1."
        }
        let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        guard path.hasSuffix("/v1") else {
            return "The address should end in /v1, for example http://localhost:1234/v1."
        }
        return nil
    }

    /// The warning shown at the top of Settings when `settings.json` could
    /// not be read and defaults are in use.
    /// - Parameter loadError: The load error, or `nil` when it loaded.
    /// - Returns: The warning text, or `nil`.
    public static func loadWarning(_ loadError: (any Error)?) -> String? {
        guard let loadError else { return nil }
        let m = ErrorMessages.message(for: loadError)
        return "\(m.title). \(m.detail) Your settings file is not changed until you edit a setting here; the first change saves every setting shown."
    }
}

/// What the model picker shows about the saved model.
public enum ModelAvailability: Hashable, Sendable {
    /// The server has not been asked yet.
    case unknown
    /// The saved model is on the server.
    case available
    /// The server answered but does not serve the saved model.
    case missing(saved: String, available: [String])
    /// No model is saved.
    case noneSaved(available: [String])
    /// The server did not answer.
    case unreachable(String)

    /// Decides availability from a probe.
    /// - Parameters:
    ///   - saved: The model in settings.
    ///   - probe: The probe result, or `nil` before probing.
    /// - Returns: The state. A missing model is reported, never replaced.
    public static func of(saved: String, probe: ProbeResult?) -> ModelAvailability {
        guard let probe else { return .unknown }
        guard probe.isReachable else {
            switch probe {
            case .failed(let e): return .unreachable(ErrorMessages.message(for: e).detail)
            case .otherError(let s): return .unreachable(s)
            case .reachable: return .unknown
            }
        }
        let models = probe.models
        if saved.trimmingCharacters(in: .whitespaces).isEmpty { return .noneSaved(available: models) }
        return models.contains(saved) ? .available : .missing(saved: saved, available: models)
    }

    /// The line under the picker; `nil` when there is nothing to say.
    public var message: String? {
        switch self {
        case .unknown, .available: return nil
        case .missing(let saved, let available):
            let list = available.isEmpty ? "The server lists no models." : "Pick one of the \(available.count) it serves."
            return "“\(saved)” is not on this server. \(list) Summaries fail until you pick one."
        case .noneSaved(let available):
            return available.isEmpty ? "The server lists no models. Load one in your model server." : "Pick a model."
        case .unreachable(let why):
            return why
        }
    }
}

/// The "Keep audio" choices. Transcripts, notes and summaries are always kept.
public enum KeepAudioOption: Hashable, Sendable, CaseIterable {
    case forever, days7, days30, days90

    /// The value of `AppSettings.keepAudioDays`.
    public var days: Int? {
        switch self {
        case .forever: return nil
        case .days7: return 7
        case .days30: return 30
        case .days90: return 90
        }
    }

    /// The choice as the picker shows it.
    public var label: String {
        switch self {
        case .forever: return "Forever"
        case .days7: return "7 days, then delete audio"
        case .days30: return "30 days, then delete audio"
        case .days90: return "90 days, then delete audio"
        }
    }

    /// The option for a stored value.
    /// - Parameter days: `AppSettings.keepAudioDays`.
    /// - Returns: The matching option, or `nil` for a value the picker does
    ///   not offer (shown as "Custom: N days" by the view, never rewritten).
    public static func from(days: Int?) -> KeepAudioOption? {
        allCases.first { $0.days == days }
    }
}

/// The speech model's state, mirroring the platform's `SpeechAssetState`
/// so the wording can be tested without the Speech framework.
public enum SpeechModelState: String, Hashable, Sendable, CaseIterable {
    case unsupported, supported, downloading, installed
}

/// The speech model status line in Settings.
public enum SpeechModelText {
    /// - Parameters:
    ///   - state: The model's state for the chosen language.
    ///   - language: Display name of the language.
    /// - Returns: The status text, and whether to offer the "Download speech
    ///   model" button. The download starts only when that button is clicked.
    public static func status(_ state: SpeechModelState, language: String) -> (text: String, offerDownload: Bool) {
        switch state {
        case .installed: return ("\(language) · on this Mac", false)
        case .downloading: return ("\(language) · downloading…", false)
        case .supported:
            return ("\(language) · not downloaded yet. Recordings are saved, but cannot be transcribed until it is.", true)
        case .unsupported: return ("\(language) is not supported for on-device transcription.", false)
        }
    }
}

/// The "AI tools (MCP)" setup text. Model Context Protocol (MCP) lets an AI
/// assistant read the meetings folder through the bundled `matu-mcp`.
public enum MCPConfig {
    /// The JSON snippet for a client's MCP configuration file.
    /// - Parameter executablePath: Absolute path to `matu-mcp`.
    /// - Returns: Pretty JSON with one server named `matu`.
    public static func json(executablePath: String) -> String {
        let escaped = executablePath
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {
          "mcpServers": {
            "matu": {
              "command": "\(escaped)"
            }
          }
        }
        """
    }

    /// A one-line command that registers the server with Claude Code.
    /// - Parameter executablePath: Absolute path to `matu-mcp`.
    /// - Returns: `claude mcp add matu -- '<path>'`, single-quoted for the shell.
    public static func setupCommand(executablePath: String) -> String {
        "claude mcp add matu -- '\(executablePath.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

/// The calendar card at the top of the menu.
public enum CalendarCardText {
    /// - Parameters:
    ///   - event: The matched event.
    ///   - now: The current time.
    ///   - timeZone: Zone for the start time.
    /// - Returns: The heading ("From your calendar · starts in 2 min") and
    ///   the detail line ("14:00 · Zoom · with Advisor"); unknown parts are
    ///   left out.
    public static func lines(_ event: CalendarEvent, now: Date, timeZone: TimeZone) -> (heading: String, detail: String) {
        var detail = [TimeDisplay.clockTime(event.start, timeZone: timeZone)]
        if let url = event.meetingURL, let service = service(of: url) { detail.append(service) }
        if !event.attendees.isEmpty { detail.append("with \(ConsentMessage.joinNames(event.attendees))") }
        return ("From your calendar · \(TimeDisplay.relativeStart(event.start, now: now))",
                detail.joined(separator: " · "))
    }

    /// The call service named by a meeting link's host.
    static func service(of url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let known: [(String, String)] = [("zoom.us", "Zoom"), ("meet.google.com", "Google Meet"),
                                         ("teams.microsoft.com", "Teams"), ("teams.live.com", "Teams"),
                                         ("webex.com", "Webex"), ("whereby.com", "Whereby")]
        return known.first { host == $0.0 || host.hasSuffix("." + $0.0) }?.1
    }
}
