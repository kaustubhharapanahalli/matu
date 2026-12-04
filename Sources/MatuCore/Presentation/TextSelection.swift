import Foundation

/// Keeps a text view's selection valid when its text is replaced.
///
/// AppKit's `NSTextView.selectedRanges` must be non-empty, and every range
/// must lie inside the text; otherwise the setter throws
/// `NSInvalidArgumentException`. The notepad replaces its text from SwiftUI
/// when the meeting changes underneath it (a summary finishing or failing
/// rewrites the note). Filtering out ranges past the new end could leave an
/// empty array, which threw inside a SwiftUI update and crashed the app
/// seconds later (2026-12-03).
public enum TextSelection {
    /// The selection to set after the text changes to `length` UTF-16 units.
    ///
    /// Args:
    ///   ranges: The selection before the change.
    ///   length: The new text's length, as `(text as NSString).length`.
    ///
    /// Returns: At least one range. Each range is cut to end at `length`;
    /// one that starts past it becomes a cursor at the end. Duplicates are
    /// dropped and the result is sorted by location, as AppKit expects.
    ///
    /// Examples:
    ///   `clamped([], toLength: 7)` is `[NSRange(location: 7, length: 0)]`.
    public static func clamped(_ ranges: [NSRange], toLength length: Int) -> [NSRange] {
        let end = max(0, length)
        var result: [NSRange] = []
        for r in ranges {
            let start = min(max(0, r.location), end)
            let stop = min(max(start, NSMaxRange(r)), end)
            let fixed = NSRange(location: start, length: stop - start)
            if !result.contains(fixed) { result.append(fixed) }
        }
        result.sort { ($0.location, $0.length) < ($1.location, $1.length) }
        return result.isEmpty ? [NSRange(location: end, length: 0)] : result
    }
}
