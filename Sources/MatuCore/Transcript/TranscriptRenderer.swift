import Foundation

/// Renders a merged transcript as `transcript.md`.
///
/// Layout:
///
/// ```markdown
/// # Advisor sync
///
/// 2026-11-30 14:00
///
/// **[00:00] Me:** Hi, thanks for making time.
///
/// **[00:04] Advisor:** Of course. Shall we start with the draft?
/// ```
///
/// Consecutive segments by the same speaker are joined into one paragraph,
/// stamped with the first segment's start.
public enum TranscriptRenderer {
    /// Text written when there is no speech, so the file is never silently empty.
    public static let noSpeechLine = "_No speech found._"

    /// Renders `transcript.md`.
    ///
    /// Segments are rendered in the order given (merge them first). Text is
    /// trimmed and every run of whitespace, including newlines, becomes one
    /// space, so transcribed text can never start a new heading or paragraph.
    /// Segments left empty are skipped; if none remain the body is
    /// ``noSpeechLine``. Output ends with exactly one newline and does not
    /// depend on the process locale or time zone.
    ///
    /// - Parameters:
    ///   - title: Meeting title, flattened to one line; a blank title renders
    ///     as "Untitled meeting".
    ///   - date: When the meeting started, shown as `yyyy-MM-dd HH:mm`.
    ///   - segments: The merged transcript.
    ///   - speakerNames: Display names overriding ``Speaker/label``, for
    ///     example `[.others: "Advisor"]` on a one-to-one call. Blank names are
    ///     ignored.
    ///   - timeZone: Zone the date is shown in. Passed explicitly so output
    ///     does not depend on the Mac's settings.
    /// - Returns: The Markdown text.
    public static func markdown(title: String,
                                date: Date,
                                segments: [TranscriptSegment],
                                speakerNames: [Speaker: String] = [:],
                                timeZone: TimeZone) -> String {
        let names = segments.map { s in
            speakerNames[s.speaker].map(oneLine).flatMap { $0.isEmpty ? nil : $0 } ?? s.speaker.label
        }
        return markdown(title: title, date: date, segments: segments, lineNames: names, timeZone: timeZone)
    }

    /// Renders `transcript.md` with a name for every line, as tagged with
    /// personas. Consecutive lines of the same track and name form
    /// one paragraph, so a line tagged with another person starts a new one.
    ///
    /// - Parameters:
    ///   - title: The meeting title.
    ///   - date: The meeting's start.
    ///   - segments: The transcript.
    ///   - lineNames: One name per segment; a missing or blank name falls back
    ///     to the track label.
    ///   - timeZone: For the date line.
    /// - Returns: The Markdown, ending in a newline.
    public static func markdown(title: String, date: Date, segments: [TranscriptSegment],
                                lineNames: [String], timeZone: TimeZone) -> String {
        var heading = oneLine(title)
        if heading.isEmpty { heading = "Untitled meeting" }

        var out = "# \(heading)\n\n\(formatDate(date, timeZone: timeZone))\n"

        var paragraphs: [(speaker: Speaker, name: String, start: Double, texts: [String])] = []
        for (i, s) in segments.enumerated() {
            let text = oneLine(s.text)
            guard !text.isEmpty else { continue }
            let given = i < lineNames.count ? oneLine(lineNames[i]) : ""
            let name = given.isEmpty ? s.speaker.label : given
            if let last = paragraphs.last, last.speaker == s.speaker, last.name == name {
                paragraphs[paragraphs.count - 1].texts.append(text)
            } else {
                paragraphs.append((s.speaker, name, s.start, [text]))
            }
        }

        if paragraphs.isEmpty {
            out += "\n\(noSpeechLine)\n"
            return out
        }
        for p in paragraphs {
            out += "\n**[\(TimeFormat.clock(p.start))] \(p.name):** \(p.texts.joined(separator: " "))\n"
        }
        return out
    }

    private static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    private static func formatDate(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        func pad(_ n: Int?, _ width: Int) -> String {
            let s = String(n ?? 0)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        return "\(pad(c.year, 4))-\(pad(c.month, 2))-\(pad(c.day, 2)) \(pad(c.hour, 2)):\(pad(c.minute, 2))"
    }
}
