import Foundation

/// One row of the transcript view: a spoken segment, or one of the user's Marks.
public enum TranscriptRow: Hashable, Sendable {
    /// `index` is the segment's position in the transcript.
    case segment(index: Int, segment: TranscriptSegment, speakerName: String)
    case mark(time: Double, text: String)

    /// The row's start time, used for ordering and jumps.
    public var time: Double {
        switch self {
        case .segment(_, let s, _): return s.start
        case .mark(let t, _): return t
        }
    }
}

/// Which audio the transcript player plays.
public enum PlaybackTrack: String, Hashable, Sendable, CaseIterable {
    case both, me, others

    /// The choice as the player shows it.
    public var label: String {
        switch self {
        case .both: return "Both"
        case .me: return "Me"
        case .others: return "Others"
        }
    }

    /// Volumes of the microphone and system tracks.
    public var volumes: (mic: Float, system: Float) {
        switch self {
        case .both: return (1, 1)
        case .me: return (1, 0)
        case .others: return (0, 1)
        }
    }
}

/// View logic of the Transcript tab.
public enum TranscriptPresentation {
    /// Playback speeds, cycled by the speed button.
    public static let speeds: [Float] = [1, 1.25, 1.5, 2]

    /// The speed after `current`; an unknown speed goes back to 1×.
    public static func nextSpeed(after current: Float) -> Float {
        guard let i = speeds.firstIndex(of: current) else { return 1 }
        return speeds[(i + 1) % speeds.count]
    }

    /// "1×", "1.25×".
    public static func speedLabel(_ speed: Float) -> String {
        let s = speed == speed.rounded() ? String(Int(speed)) : String(format: "%g", speed)
        return s + "×"
    }

    /// The names speakers are shown with in one meeting.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - renames: The user's renames for this meeting.
    ///   - nameOtherPerson: Settings "Name the other person on one-to-one
    ///     calls": with exactly one attendee on a call, Others shows that name.
    /// - Returns: A name for every speaker. A blank rename is ignored.
    public static func speakerNames(_ meeting: Meeting, renames: [Speaker: String],
                                    nameOtherPerson: Bool) -> [Speaker: String] {
        var names: [Speaker: String] = [:]
        for s in [Speaker.me, .others, .room] { names[s] = s.label }
        if nameOtherPerson, meeting.mode == .call, let people = meeting.attendees, people.count == 1,
           !people[0].trimmingCharacters(in: .whitespaces).isEmpty {
            names[.others] = people[0]
        }
        for (s, n) in renames {
            let t = n.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { names[s] = t }
        }
        return names
    }

    /// Segments and Marks in time order; a Mark comes before a segment that
    /// starts at the same second.
    /// - Parameters:
    ///   - segments: The transcript.
    ///   - notes: The notes; only Marks with a time are used.
    ///   - names: From `speakerNames`.
    ///   - query: "Find in transcript": rows whose text or speaker contains
    ///     it (case- and diacritic-insensitive). Blank shows everything.
    /// - Returns: The rows.
    public static func rows(segments: [TranscriptSegment], notes: [NoteLine],
                            names: [Speaker: String], query: String = "") -> [TranscriptRow] {
        var rows: [TranscriptRow] = segments.enumerated().map {
            .segment(index: $0.offset, segment: $0.element, speakerName: names[$0.element.speaker] ?? $0.element.speaker.label)
        }
        for n in notes where n.isMark {
            if let t = n.time { rows.append(.mark(time: t, text: n.text)) }
        }
        rows = rows.enumerated().sorted { a, b in
            if a.element.time != b.element.time { return a.element.time < b.element.time }
            let am = { if case .mark = a.element { return 0 } else { return 1 } }()
            let bm = { if case .mark = b.element { return 0 } else { return 1 } }()
            if am != bm { return am < bm }
            return a.offset < b.offset
        }.map(\.element)
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return rows }
        return rows.filter { row in
            switch row {
            case .segment(_, let s, let name): return contains(s.text, q) || contains(name, q)
            case .mark(_, let text): return contains(text, q) || contains("Marker", q)
            }
        }
    }

    /// The segment playing at `time`: the last one that starts at or before it.
    /// - Returns: Its index, or `nil` before the first segment or when empty.
    public static func segmentIndex(at time: Double, in segments: [TranscriptSegment]) -> Int? {
        var found: Int?
        for (i, s) in segments.enumerated() {
            if s.start <= time { found = i } else { break }
        }
        return found
    }

    /// "12:04 / 48:12".
    public static func playerLabel(position: Double, duration: Double) -> String {
        "\(TimeDisplay.elapsed(position)) / \(TimeDisplay.elapsed(duration))"
    }

    /// The label of a Mark row: "Marker · 23:41", plus its text if any.
    public static func markLabel(time: Double, text: String) -> String {
        let base = "Marker · \(TimeDisplay.elapsed(time))"
        return text.isEmpty ? base : "\(base) · \(text)"
    }

    static func contains(_ s: String, _ q: String) -> Bool {
        s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
