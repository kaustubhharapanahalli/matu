import Foundation

/// State of the "Ask this meeting" inspector on the right of the Paper page.
///
/// It opens and closes with the Ask button and stays open when the user moves
/// to another meeting; the half-typed question belongs to one meeting and is
/// cleared when the meeting changes.
public struct AskInspectorState: Hashable, Sendable {
    /// The questions offered before anything is typed.
    public static let suggestions = ["What did I promise?", "Who owns what?"]
    /// The caption under the field, so answers are read as drafts.
    public static let caption = "Answers come from this meeting's transcript and cite their times. Check them."

    /// Whether the Ask inspector is showing.
    public var isOpen = false
    /// The question being typed.
    public var draft = ""
    public private(set) var meetingID: String?

    /// A closed inspector with an empty draft.
    public init() {}

    /// Opens a closed inspector and closes an open one.
    public mutating func toggle() { isOpen.toggle() }

    /// Points the inspector at a meeting; a different meeting clears the draft.
    public mutating func show(meetingID: String) {
        if meetingID != self.meetingID { draft = "" }
        self.meetingID = meetingID
    }

    /// Takes the draft as a question to send.
    /// - Parameters:
    ///   - hasTranscript: Whether the meeting has a transcript to ask about.
    ///   - busy: Whether an answer is still coming.
    /// - Returns: The trimmed question, clearing the draft; `nil` (keeping the
    ///   draft) when it is blank or asking is unavailable.
    public mutating func submit(hasTranscript: Bool, busy: Bool) -> String? {
        let q = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, Self.unavailableReason(hasTranscript: hasTranscript, busy: busy) == nil else { return nil }
        draft = ""
        return q
    }

    /// Why asking is unavailable right now, or `nil` when it is available.
    public static func unavailableReason(hasTranscript: Bool, busy: Bool) -> String? {
        if !hasTranscript { return "There is no transcript to ask about yet." }
        if busy { return "Answering the last question…" }
        return nil
    }
}
