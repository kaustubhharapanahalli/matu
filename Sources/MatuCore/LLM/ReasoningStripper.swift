import Foundation

/// Removes `<think>…</think>` reasoning that local reasoning models (Qwen3,
/// DeepSeek-R1 distills, and others) put in the assistant message.
///
/// Rules, applied until none matches, then the result is trimmed of
/// surrounding whitespace and newlines:
///
/// 1. A `</think>` with no `<think>` before it removes everything up to and
///    including that tag. Some chat templates put the opening tag in the
///    prompt, so the model's output starts with reasoning and only the
///    closing tag appears.
/// 2. A `<think>` and the next `</think>` after it are removed with
///    everything between them, across lines.
/// 3. A `<think>` with no `</think>` after it (output cut off mid-reasoning)
///    removes everything from the tag to the end.
///
/// Tags are matched exactly and case-sensitively; the bare word "think" is
/// never touched.
///
/// ```swift
/// ReasoningStripper.strip("<think>plan</think>\nThe answer.") // "The answer."
/// ```
public enum ReasoningStripper {
    private static let open = "<think>"
    private static let close = "</think>"

    /// Returns `text` with all reasoning removed and whitespace trimmed.
    ///
    /// - Parameters:
    ///   - text: Raw assistant content from the model.
    /// - Returns: The answer text. Empty when the model produced only
    ///   reasoning.
    public static func strip(_ text: String) -> String {
        var s = text
        while true {
            let openRange = s.range(of: open)
            let closeRange = s.range(of: close)
            if let c = closeRange, openRange == nil || c.lowerBound < openRange!.lowerBound {
                // Rule 1: orphan closing tag.
                s.removeSubrange(s.startIndex..<c.upperBound)
            } else if let o = openRange {
                if let c = s.range(of: close, range: o.upperBound..<s.endIndex) {
                    // Rule 2: a closed block.
                    s.removeSubrange(o.lowerBound..<c.upperBound)
                } else {
                    // Rule 3: an unclosed block runs to the end.
                    s.removeSubrange(o.lowerBound..<s.endIndex)
                }
            } else {
                break
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
