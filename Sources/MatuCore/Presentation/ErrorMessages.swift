import Foundation

/// Something the user can do about an error, offered as a button.
public enum SuggestedAction: Hashable, Sendable {
    case openMicrophoneSettings
    case openScreenRecordingSettings
    case openCalendarSettings
    /// Offer the download; never start it without a click.
    case downloadSpeechModel(localeIdentifier: String)
    /// Open Matu's Settings (model server, model, context length, language).
    case openSettings
    /// Run "Summarise again".
    case summarizeAgain

    /// The button title.
    public var title: String {
        switch self {
        case .openMicrophoneSettings, .openScreenRecordingSettings, .openCalendarSettings:
            return "Open System Settings"
        case .downloadSpeechModel: return "Download speech model…"
        case .openSettings: return "Open Settings"
        case .summarizeAgain: return "Summarise again"
        }
    }
}

/// An error as the user reads it: a short title, one or two plain
/// sentences, and an optional action.
public struct UserMessage: Hashable, Sendable {
    /// The short title.
    public var title: String
    /// One or two plain sentences on what happened and what to do.
    public var detail: String
    /// The button offered with the message, if any.
    public var action: SuggestedAction?

    /// Creates a message; every parameter sets the property of the same name.
    public init(title: String, detail: String, action: SuggestedAction? = nil) {
        self.title = title
        self.detail = detail
        self.action = action
    }
}

/// Maps every error the app can meet to a `UserMessage`.
///
/// Each known error type has its own wording; anything else is shown with
/// its own description, never hidden behind a generic "Something went wrong"
/// alone.
public enum ErrorMessages {
    /// - Parameter error: Any error.
    /// - Returns: The message to show.
    public static func message(for error: any Error) -> UserMessage {
        switch error {
        case let e as CaptureError: return capture(e)
        case let e as TranscriptionError: return transcription(e)
        case let e as ChatModelError: return chat(e)
        case let e as SummaryError: return summary(e)
        case let e as StoreError: return store(e)
        case let e as CalendarError: return calendar(e)
        case let e as SearchError: return search(e)
        case let e as PipelineError: return pipeline(e)
        case let e as SettingsError: return settings(e)
        case let e as AskError: return ask(e)
        case let e as RecorderTransitionError:
            if case let .invalid(from, event) = e {
                return UserMessage(title: "That can't be done now",
                                   detail: "The recorder is \(from.rawValue) and cannot \(event.rawValue).")
            }
            return UserMessage(title: "That can't be done now", detail: "\(e)")
        case let e as CustomStringConvertible:
            return UserMessage(title: "Something went wrong", detail: e.description)
        default:
            return UserMessage(title: "Something went wrong", detail: String(describing: error))
        }
    }

    /// The display name of a language, such as "English (United States)".
    public static func languageName(_ identifier: String) -> String {
        Locale(identifier: "en_US").localizedString(forIdentifier: identifier) ?? identifier
    }

    static func capture(_ e: CaptureError) -> UserMessage {
        switch e {
        case .permissionDenied(.microphone):
            return UserMessage(
                title: "Microphone access is off",
                detail: "Matu needs the microphone to record. Nothing was recorded. Allow it in System Settings › Privacy & Security › Microphone.",
                action: .openMicrophoneSettings)
        case .permissionDenied(.systemAudio):
            return UserMessage(
                title: "Call audio is not allowed",
                detail: "An online call records the other side through Screen & System Audio Recording. Nothing was recorded. Allow it in System Settings, or record in person (microphone only).",
                action: .openScreenRecordingSettings)
        case .alreadyRecording:
            return UserMessage(title: "Already recording", detail: "Stop the current recording first.")
        case .notRecording:
            return UserMessage(title: "Not recording", detail: "There is no recording to pause or stop.")
        case .writeFailed(let why):
            return UserMessage(title: "Recording stopped early",
                               detail: "\(why). The audio recorded until then is saved; choose Process again on the meeting to transcribe it.")
        }
    }

    static func transcription(_ e: TranscriptionError) -> UserMessage {
        switch e {
        case .modelNotInstalled(let id):
            return UserMessage(
                title: "Speech model not installed",
                detail: "The on-device speech model for \(languageName(id)) is not on this Mac. Download it in Settings; Matu never switches to another language.",
                action: .downloadSpeechModel(localeIdentifier: id))
        case .unsupportedLocale(let id):
            return UserMessage(
                title: "Language not supported",
                detail: "On-device transcription does not support \(languageName(id)). Choose another language in Settings.",
                action: .openSettings)
        case .unreadableAudio(let why):
            return UserMessage(title: "Audio could not be read", detail: why)
        }
    }

    /// A wait in plain words: "10 minutes", "1 minute", "45 seconds".
    static func waitDescription(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        if s >= 60, s % 60 == 0 {
            return s == 60 ? "1 minute" : "\(s / 60) minutes"
        }
        return s == 1 ? "1 second" : "\(s) seconds"
    }

    static func chat(_ e: ChatModelError) -> UserMessage {
        switch e {
        case .serverUnreachable(let url):
            return UserMessage(
                title: "Model server offline",
                detail: "Nothing answered at \(url.absoluteString). Start LM Studio, Ollama or mlx_lm.server, then summarise again. The transcript is saved.",
                action: .summarizeAgain)
        case .timedOut(let url, let seconds):
            return UserMessage(
                title: "Model server took too long",
                detail: "The model server at \(url.absoluteString) did not answer within \(waitDescription(seconds)), so Matu stopped waiting. The model may be stuck repeating itself, or too slow for this Mac. Summarise again, or choose a smaller model in Settings. The transcript is saved.",
                action: .summarizeAgain)
        case .answerCutOff(let maxTokens):
            let limit = maxTokens.map { "Matu's limit of \($0) tokens" } ?? "the server's token limit"
            return UserMessage(
                title: "Model answer cut off",
                detail: "The model's answer reached \(limit) without finishing, so it was not used. The model may be repeating itself; summarise again or choose another model in Settings.",
                action: .openSettings)
        case .modelNotFound(let requested, let available):
            let list = available.isEmpty ? "The server lists no models." : "It serves: \(available.joined(separator: ", "))."
            return UserMessage(
                title: "Model not on the server",
                detail: "“\(requested)” is not served at this address. \(list) Pick a model in Settings; Matu never uses another model on its own.",
                action: .openSettings)
        case .http(let status, let body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let short = trimmed.count > 200 ? String(trimmed.prefix(200)) + "…" : trimmed
            return UserMessage(title: "Model server error \(status)",
                               detail: short.isEmpty ? "The server gave no details." : short)
        case .badResponse(let why):
            return UserMessage(title: "Unexpected answer from the model server", detail: why)
        case .contextExceeded(let serverContext):
            let size = serverContext.map { "with \($0) tokens of context" } ?? "with a smaller context than Matu planned for"
            return UserMessage(
                title: "Model loaded with too little context",
                detail: "The model server has the model loaded \(size), and the request did not fit even after Matu split it. Load the model with a larger context in the server, or lower the context size in Settings.",
                action: .openSettings)
        case .loadFailed(let model, let tokens, let reason):
            return UserMessage(
                title: "Model could not be loaded",
                detail: "The model server could not load “\(model)” with \(tokens) tokens of context: \(reason) A larger context needs more memory; lower it in Settings and try again.",
                action: .openSettings)
        }
    }

    static func summary(_ e: SummaryError) -> UserMessage {
        switch e {
        case .noSpeech:
            return UserMessage(title: "No speech found",
                               detail: "The recording has no words, so there is nothing to summarise.")
        case .contextTooSmall:
            return UserMessage(title: "Context window too small",
                               detail: e.description + " Raise the context length in Settings if the model allows it.",
                               action: .openSettings)
        case .invalidOutput:
            return UserMessage(title: "The model's answer was not usable",
                               detail: "It failed the summary checks twice, so no summary was saved. Try again or pick another model.",
                               action: .summarizeAgain)
        default:
            return UserMessage(title: "The model's answer was not usable", detail: e.description,
                               action: .summarizeAgain)
        }
    }

    static func store(_ e: StoreError) -> UserMessage {
        let title: String
        switch e {
        case .writeFailed, .alreadyExists, .notTextFile: title = "Meeting could not be saved"
        case .corrupt, .unsupportedSchemaVersion, .idMismatch, .notFound, .invalidID: title = "Meeting could not be read"
        case .trashUnavailable: title = "Could not move to the Trash"
        case .rootNotDirectory, .rootUnreadable: title = "Meetings folder unavailable"
        }
        return UserMessage(title: title, detail: e.description)
    }

    static func calendar(_ e: CalendarError) -> UserMessage {
        switch e {
        case .accessDenied:
            return UserMessage(
                title: "Calendar access is off",
                detail: "Matu records without the calendar, so titles, attendees and templates are not filled in. Allow access in System Settings › Privacy & Security › Calendars, or turn off “Use my calendar”.",
                action: .openCalendarSettings)
        }
    }

    static func search(_ e: SearchError) -> UserMessage {
        switch e {
        case .invalidLimit(let n):
            return UserMessage(title: "Search failed", detail: "The result limit \(n) is not valid.")
        }
    }

    static func pipeline(_ e: PipelineError) -> UserMessage {
        switch e {
        case .alreadyRunning:
            return UserMessage(title: "Already processing",
                               detail: "This meeting is already being transcribed or summarised. Wait for that to finish.")
        case .invalidRetentionDays(let days):
            return UserMessage(title: "Audio retention is not valid",
                               detail: "Audio must be kept for at least 1 day (the setting is \(days)). No audio was deleted.")
        }
    }

    static func settings(_ e: SettingsError) -> UserMessage {
        switch e {
        case .unreadable(let path, let reason):
            return UserMessage(title: "Settings could not be read",
                               detail: "\(path) could not be read: \(reason). Defaults are used for now.")
        case .corrupt(let path, let reason):
            return UserMessage(title: "Settings could not be read",
                               detail: "\(path) is not valid settings (\(reason)). Defaults are used for now.")
        case .unsupportedSchemaVersion(let found, let supported):
            return UserMessage(title: "Settings are from a newer version of Matu",
                               detail: "The settings file is version \(found); this Matu reads version \(supported). Update Matu, or defaults are used for now.")
        case .writeFailed(let path, let reason):
            return UserMessage(title: "Settings could not be saved",
                               detail: "\(path) could not be written: \(reason). The previous file is unchanged.")
        }
    }

    static func ask(_ e: AskError) -> UserMessage {
        switch e {
        case .emptyQuestion:
            return UserMessage(title: "Type a question first", detail: "The question is empty.")
        case .invalidDuration:
            return UserMessage(title: "The question could not be answered",
                               detail: "This meeting's length is not valid, so times in the answer cannot be checked.")
        case .contextTooSmall(let contextTokens, let needed):
            return UserMessage(title: "The model's context is too small",
                               detail: "Answering needs about \(needed) tokens; the context length is set to \(contextTokens). Raise it in Settings.",
                               action: .openSettings)
        case .invalidOutput:
            return UserMessage(title: "The model's answer could not be read",
                               detail: "The model did not answer in the expected format, even after a retry. Try again, or choose another model.")
        case .noTranscript:
            return UserMessage(title: "No transcript yet",
                               detail: "This meeting has no transcript to answer from. Transcribe it first.")
        }
    }

    /// Shown when the Custom server preset has no address, so nothing can be sent.
    public static let noServerAddress = UserMessage(
        title: "No model server address",
        detail: "Choose a server in Settings, or enter your custom server's address (ending in /v1).",
        action: .openSettings)
}
