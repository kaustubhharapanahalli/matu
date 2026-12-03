import Foundation

/// The recorder's notepad: free text whose lines become `NoteLine`s, each
/// stamped with the recording time at which the line was begun.
///
/// Rules:
///
/// - A line's time is set when it first gets non-blank text, and kept while
///   it is edited. A line cleared to blank loses its time; typing on it again
///   stamps it anew.
/// - Edits are matched to the old text by common leading and trailing lines,
///   so editing one line keeps every other line's time. Splitting a line with
///   Return keeps the time on the first part and stamps the second now.
/// - A Mark (⌘⇧M) appends a line `◆ mm:ss`. Any line starting with `◆` is a
///   Mark; text after the optional time becomes the Mark's text, so
///   `◆ 23:41 warm-up` is a Mark with text "warm-up".
///
/// The model is a value type with no clock: callers pass the recorder's
/// elapsed time into every edit, so it is deterministic.
public struct NotepadModel: Hashable, Sendable {
    /// The text as shown in the editor.
    public private(set) var text: String
    /// One entry per line of `text`.
    private var times: [Double?]

    /// The glyph that starts a Mark line.
    public static let markGlyph = "◆"

    /// - Parameter text: Initial text. Its lines have no time (typed before
    ///   recording started).
    public init(text: String = "") {
        self.text = text
        self.times = Array(repeating: nil, count: Self.split(text).count)
    }

    /// Applies an edit from the text editor.
    /// - Parameters:
    ///   - newText: The editor's full new text.
    ///   - elapsed: Recorder seconds now, or `nil` when not recording.
    public mutating func edit(to newText: String, at elapsed: Double?) {
        let old = Self.split(text)
        let new = Self.split(newText)
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }

        var newTimes: [Double?] = Array(times[0..<prefix])
        let oldMiddle = old.count - prefix - suffix
        let newMiddle = new.count - prefix - suffix
        for i in 0..<newMiddle {
            newTimes.append(i < oldMiddle ? times[prefix + i] : nil)
        }
        newTimes.append(contentsOf: times[(old.count - suffix)..<old.count])

        for (i, line) in new.enumerated() {
            if Self.isBlank(line) {
                newTimes[i] = nil
            } else if newTimes[i] == nil, (prefix..<(prefix + newMiddle)).contains(i) {
                // Only lines this edit touched take the time: untouched lines typed
                // before recording keep no time.
                newTimes[i] = elapsed
            }
        }
        text = newText
        times = newTimes
    }

    /// Adds a bare Mark at the end, on its own line, followed by an empty line
    /// to type on.
    /// - Parameter elapsed: Recorder seconds now.
    public mutating func addMark(at elapsed: Double) {
        var t = text
        if !t.isEmpty, !t.hasSuffix("\n") { t += "\n" }
        t += Self.markLabel(elapsed) + "\n"
        edit(to: t, at: elapsed)
    }

    /// The label of a Mark line, for example `◆ 23:41`.
    public static func markLabel(_ elapsed: Double) -> String {
        "\(markGlyph) \(TimeDisplay.elapsed(elapsed))"
    }

    /// The notes to save: every non-blank line, trimmed, in order.
    public var lines: [NoteLine] {
        zip(Self.split(text), times).compactMap { line, time in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix(Self.markGlyph) {
                return NoteLine(text: Self.markText(trimmed), time: time, isMark: true)
            }
            return NoteLine(text: trimmed, time: time, isMark: false)
        }
    }

    /// The time gutter beside the editor: one entry per paragraph of
    /// `text`, blank lines included, so entry `i` labels paragraph `i`.
    public var gutter: [GutterLine] {
        zip(Self.split(text), times).map { line, time in
            GutterLine(label: time.map(TimeDisplay.elapsed) ?? "",
                       isMark: line.trimmingCharacters(in: .whitespaces).hasPrefix(Self.markGlyph))
        }
    }

    /// Text of a Mark line after the glyph and an optional time.
    static func markText(_ line: String) -> String {
        var rest = line.dropFirst(markGlyph.count).trimmingCharacters(in: .whitespaces)
        if let first = rest.split(separator: " ", maxSplits: 1).first, TimeFormat.parse(String(first)) != nil {
            rest = String(rest.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        }
        return rest
    }

    static func split(_ s: String) -> [String] {
        s.components(separatedBy: "\n")
    }

    static func isBlank(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// One entry of the notepad's time gutter.
public struct GutterLine: Hashable, Sendable {
    /// The line's time as `mm:ss`, or empty for an untimed or blank line.
    public var label: String
    /// Whether the line is a Mark.
    public var isMark: Bool

    /// Creates a gutter line; every parameter sets the property of the same name.
    public init(label: String, isMark: Bool) {
        self.label = label
        self.isMark = isMark
    }
}

/// Renders the notepad's lines as `notes.md`.
public enum NotesMarkdown {
    /// - Parameters:
    ///   - lines: The note lines and Marks.
    ///   - title: The meeting title.
    /// - Returns: `# Notes — <title>`, then one list item per line:
    ///   `- [mm:ss] text`, Marks as `- ◆ [mm:ss] text` (or `Mark` when
    ///   bare), untimed lines without a time; `_No notes._` when empty. Ends
    ///   in one newline.
    public static func render(_ lines: [NoteLine], title: String) -> String {
        let heading = ActionItems.oneLine(title)
        var out = "# Notes — \(heading.isEmpty ? "Untitled meeting" : heading)\n\n"
        if lines.isEmpty { return out + "_No notes._\n" }
        for line in lines {
            let time = line.time.map { "[\(TimeDisplay.elapsed($0))] " } ?? ""
            let text = ActionItems.oneLine(line.text)
            if line.isMark {
                out += "- \(NotepadModel.markGlyph) \(time)\(text.isEmpty ? "Mark" : text)\n"
            } else {
                out += "- \(time)\(text)\n"
            }
        }
        return out
    }
}

/// Decides when the notepad is saved: after a quiet pause in typing, and at
/// least every `maxWait` seconds while typing goes on, so a crash loses at
/// most a few seconds of notes.
public struct SaveDebouncer: Hashable, Sendable {
    /// Intervals that cannot work together.
    public enum ConfigError: Error, Equatable, Sendable {
        /// `quiet` must be > 0 and `maxWait` ≥ `quiet`.
        case invalidIntervals(quiet: Double, maxWait: Double)
    }

    /// Seconds without typing after which the notes are saved.
    public let quiet: TimeInterval
    /// The longest time, in seconds, an edit waits unsaved while typing goes on.
    public let maxWait: TimeInterval
    private var firstUnsaved: Date?
    private var lastEdit: Date?

    /// - Parameters:
    ///   - quiet: Seconds without an edit before saving.
    ///   - maxWait: The longest an edit stays unsaved while typing continues.
    /// - Throws: `ConfigError.invalidIntervals` for non-positive or inverted values.
    public init(quiet: TimeInterval = 1.5, maxWait: TimeInterval = 10) throws {
        guard quiet > 0, quiet.isFinite, maxWait >= quiet, maxWait.isFinite else {
            throw ConfigError.invalidIntervals(quiet: quiet, maxWait: maxWait)
        }
        self.quiet = quiet
        self.maxWait = maxWait
    }

    /// Whether there are edits not yet saved.
    public var isDirty: Bool { lastEdit != nil }

    /// Records an edit.
    public mutating func noteEdit(at now: Date) {
        if firstUnsaved == nil { firstUnsaved = now }
        lastEdit = now
    }

    /// Whether to save now.
    public func shouldSave(now: Date) -> Bool {
        guard let lastEdit, let firstUnsaved else { return false }
        return now.timeIntervalSince(lastEdit) >= quiet || now.timeIntervalSince(firstUnsaved) >= maxWait
    }

    /// Records a successful save; nothing is dirty afterwards.
    public mutating func didSave() {
        firstUnsaved = nil
        lastEdit = nil
    }

    /// Records a failed save: still dirty, and retried after another quiet pause.
    public mutating func didFail(at now: Date) {
        firstUnsaved = now
        lastEdit = now
    }
}
