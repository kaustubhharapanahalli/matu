import Foundation

/// A transcript line as the Paper layout draws it: like a screenplay, the
/// speaker's name sits above their first line and the time hangs in the margin.
public enum ScreenplayLine: Hashable, Sendable {
    /// Speech. `speaker` is `nil` when the same speaker carries on from the line above.
    case speech(index: Int, time: Double, speaker: String?, text: String, isMe: Bool)
    /// A Mark, drawn as a ruled line with its label.
    case marker(time: Double, label: String)
}

/// Turns transcript rows into screenplay lines.
public enum Screenplay {
    /// - Parameters:
    ///   - rows: Rows from `TranscriptPresentation.rows`.
    ///   - filtered: `true` when a search has hidden rows; then every line names
    ///     its speaker, since the line above may not be its neighbour.
    /// - Returns: One line per row, in order.
    public static func lines(_ rows: [TranscriptRow], filtered: Bool = false) -> [ScreenplayLine] {
        var previous: String?
        return rows.map { row in
            switch row {
            case let .mark(time, text):
                previous = nil
                return .marker(time: time, label: TranscriptPresentation.markLabel(time: time, text: text))
            case let .segment(index, segment, name):
                // Compare by speaker identity and shown name, so a rename shows at once.
                let id = "\(segment.speaker.rawValue)|\(name)"
                let show = filtered || id != previous
                previous = id
                return .speech(index: index, time: segment.start, speaker: show ? name : nil,
                               text: segment.text, isMe: segment.speaker == .me)
            }
        }
    }
}
