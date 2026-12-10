import Foundation

/// The work-state forms a meeting can show. Each has
/// a word as well as a mark, so colour is never the only signal.
public enum WorkState: Hashable, Sendable {
    /// Recording: the only form that pulses.
    case running
    /// Queued, not started.
    case pending
    /// Transcribing or summarising, with the step's word.
    case loading(String)
    case done
    case error
    /// The model server could not be reached.
    case offline

    /// The word shown next to the mark.
    public var word: String {
        switch self {
        case .running: return "Recording"
        case .pending: return "Waiting"
        case .loading(let w): return w
        case .done: return "Ready"
        case .error: return "Failed"
        case .offline: return "Model server offline"
        }
    }

    /// The form for a meeting.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - hasTranscript: Unused for now beyond failure wording; kept so the
    ///     sidebar and the page ask the same question.
    public static func of(_ meeting: Meeting, hasTranscript: Bool) -> WorkState {
        switch meeting.status {
        case .recording: return .running
        case .transcribing: return .loading("Transcribing…")
        case .waitingToSummarize: return .pending
        case .summarizing: return .loading("Summarising…")
        case .ready: return .done
        case .failed: return isOffline(meeting.errorMessage) ? .offline : .error
        }
    }

    /// Whether a stored error message is the pipeline's "server unreachable"
    /// message (see `MeetingPipeline.message(for:settings:)`).
    public static func isOffline(_ message: String?) -> Bool {
        message?.hasPrefix(offlinePrefix) ?? false
    }

    static let offlinePrefix = "Could not reach the model server at "
}

/// What a failed meeting offers.
public enum FailureAction: Hashable, Sendable {
    case summarizeAgain
    /// Transcribe and summarise again from the saved recording.
    case processAgain
    case openSettings

    /// The button title.
    public var title: String {
        switch self {
        case .summarizeAgain: return "Summarise again"
        case .processAgain: return "Process again"
        case .openSettings: return "Open Settings"
        }
    }
}

/// The notice shown on a failed meeting's page.
public struct FailureNotice: Hashable, Sendable {
    /// The state pill shown beside the notice's heading.
    public var state: WorkState
    /// The notice's heading.
    public var title: String
    /// The stored reason.
    public var detail: String
    /// What was kept, so the user knows nothing is lost.
    public var saved: String
    /// The buttons offered, in order.
    public var actions: [FailureAction]

    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - hasTranscript: Whether a transcript was saved before the failure.
    /// - Returns: The notice, or `nil` when the meeting did not fail.
    public static func of(_ meeting: Meeting, hasTranscript: Bool) -> FailureNotice? {
        guard meeting.status == .failed else { return nil }
        let reason = meeting.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return FailureNotice(
            state: WorkState.of(meeting, hasTranscript: hasTranscript),
            title: hasTranscript ? "The summary failed." : "Processing failed.",
            detail: reason.isEmpty ? "No reason was recorded." : reason,
            saved: hasTranscript ? "The transcript is saved." : "The recording is kept.",
            actions: [hasTranscript ? .summarizeAgain : .processAgain, .openSettings])
    }
}

/// What the library list shows when it has no rows.
public enum LibraryEmptyState: Hashable, Sendable {
    /// No meetings at all: invite recording or importing.
    case noMeetings
    /// A search found nothing.
    case noMatches(String)
    /// A filter (Calls, In person, Open actions) has nothing.
    case filterEmpty(LibraryFilter)

    /// - Parameters:
    ///   - total: Meetings in the library.
    ///   - shown: Rows after search and filter.
    ///   - query: The search text.
    ///   - filter: The filter.
    /// - Returns: The empty state, or `nil` when rows are shown.
    public static func of(total: Int, shown: Int, query: String, filter: LibraryFilter) -> LibraryEmptyState? {
        guard shown == 0 else { return nil }
        if total == 0 { return .noMeetings }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return .noMatches(q) }
        return .filterEmpty(filter)
    }

    /// The heading of the empty library.
    public var title: String {
        switch self {
        case .noMeetings: return "No meetings yet"
        case .noMatches(let q): return "Nothing matches “\(q)”"
        case .filterEmpty(let f):
            switch f {
            case .all: return "No meetings"
            case .calls: return "No calls"
            case .inPerson: return "No in-person meetings"
            case .openActions: return "No open actions"
            }
        }
    }

    /// The sentence under the heading.
    public var detail: String {
        switch self {
        case .noMeetings:
            return "Record a call or a conversation from the menu bar, or import an audio or video file you already have."
        case .noMatches: return "Try other words, or clear the search."
        case .filterEmpty: return "Choose All to see every meeting."
        }
    }

    /// Whether the Import button is offered.
    public var showsImport: Bool { self == .noMeetings }
}
