import Foundation

/// A person who spoke in a meeting, as the summary prompt lists them.
public struct Participant: Hashable, Sendable {
    /// The name used in the transcript lines.
    public var name: String
    /// The persona's role, if it has one.
    public var role: String?
    /// The persona; `nil` for a track nobody was tagged on ("Others").
    public var personaID: String?

    /// Creates a participant.
    public init(name: String, role: String?, personaID: String?) {
        self.name = name
        self.role = role
        self.personaID = personaID
    }
}

/// Who said each line of one meeting, worked out from the meeting's speaker
/// tags and the persona book.
///
/// The name of a line is, in order of precedence:
/// 1. the persona tagged on that line;
/// 2. the persona tagged on its track;
/// 3. the person present whose voice the line has (``RosterMatcher``),
///    passed in as `voicePersonas`;
/// 4. a name given to the track without personas (a rename, or the single
///    calendar attendee of a call), passed in as `baseNames`;
/// 5. on other tracks, the line's voice ("Voice 2"), passed in as
///    `voiceNames`; on the `me` track, the user persona's name;
/// 6. the track label (Others, Room).
///
/// A tag that cannot be used (an unknown persona, or a line tag made on an
/// earlier transcript) is skipped and listed in ``problems``, so a view can
/// still show the meeting; the pipeline refuses to summarise with problems
/// (``validate()``).
public struct SpeakerAttribution: Hashable, Sendable {
    /// One name per transcript segment.
    public let names: [String]
    /// One persona id per segment; `nil` where no persona applies.
    public let personaIDs: [String?]
    /// Everyone who spoke a non-blank line, in order of first line, then
    /// the people present who did not speak.
    public let participants: [Participant]
    /// Tags that were skipped, in a fixed order: tracks, then lines.
    public let problems: [PersonaError]
    /// `true` when nothing is tagged and the user persona still has its
    /// default name. The summary prompt is then exactly as before personas.
    public let isTrivial: Bool

    /// - Parameters:
    ///   - transcript: The meeting's segments.
    ///   - assignments: Its `speakers.json`; `nil` for an untagged meeting.
    ///   - book: All personas.
    ///   - baseNames: Track names without personas, e.g. from
    ///     `TranscriptPresentation.speakerNames`. A value equal to the track's
    ///     label counts as no name.
    ///   - voiceNames: "Voice N" per line index, from ``LineVoices/names``.
    ///   - voicePersonas: The person present on each line, by line index,
    ///     from ``RosterMatcher/lines(of:transcript:voices:book:)``.
    ///   - present: The people the user said were there; those who never
    ///     spoke are still listed as participants.
    public init(transcript: [TranscriptSegment], assignments: SpeakerAssignments?, book: PersonaBook,
                baseNames: [Speaker: String], voiceNames: [Int: String] = [:],
                voicePersonas: [Int: Persona] = [:], present: [Persona] = []) {
        let a = assignments ?? SpeakerAssignments()
        var problems: [PersonaError] = []
        var unknown = Set<String>()
        func known(_ id: String) -> Persona? {
            if let p = book.persona(id) { return p }
            if unknown.insert(id).inserted { problems.append(.unknownPersona(id: id)) }
            return nil
        }
        var trackPersona: [Speaker: Persona] = [:]
        for s in Speaker.allCases { if let id = a.tracks[s], let p = known(id) { trackPersona[s] = p } }
        var linePersona: [Int: Persona] = [:]
        for l in a.lines {
            if !transcript.indices.contains(l.index) {
                problems.append(.lineOutOfRange(index: l.index, count: transcript.count))
            } else if !SpeakerAssignments.matches(l, transcript) {
                problems.append(.lineMoved(index: l.index, taggedStart: l.start, actualStart: transcript[l.index].start))
            } else if let p = known(l.personaID) {
                linePersona[l.index] = p
            }
        }

        var names: [String] = []
        var ids: [String?] = []
        var participants: [Participant] = []
        var seen = Set<String>()
        for (i, seg) in transcript.enumerated() {
            let base = baseNames[seg.speaker].map(PersonaBook.oneLine).flatMap {
                $0.isEmpty || $0 == seg.speaker.label ? nil : $0
            }
            let name: String, id: String?, role: String?
            if let p = linePersona[i] ?? trackPersona[seg.speaker] ?? voicePersonas[i] {
                (name, id, role) = (p.name, p.id, p.role)
            } else if seg.speaker == .me {
                (name, id, role) = (base ?? book.me.name, Persona.meID, book.me.role)
            } else {
                (name, id, role) = (base ?? voiceNames[i] ?? seg.speaker.label, nil, nil)
            }
            names.append(name)
            ids.append(id)
            let blank = seg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !blank, seen.insert(id ?? "name:\(name)").inserted {
                participants.append(Participant(name: name, role: role, personaID: id))
            }
        }
        for p in present where seen.insert(p.id).inserted {
            participants.append(Participant(name: p.name, role: p.role, personaID: p.id))
        }
        self.names = names
        self.personaIDs = ids
        self.participants = participants
        self.problems = problems
        self.isTrivial = a.isEmpty && voiceNames.isEmpty && voicePersonas.isEmpty && present.isEmpty
            && book.me.name == Persona.defaultMeName && book.me.role == nil
    }

    /// The attribution of a saved meeting: its tags, its voices and the
    /// people the user said were there. Every view, the pipeline and the MCP
    /// server use this, so they all name lines the same way.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - transcript: Its segments.
    ///   - assignments: Its speaker tags, if any.
    ///   - book: All personas.
    ///   - voices: Its `voices.json`, if any.
    public init(meeting: Meeting, transcript: [TranscriptSegment], assignments: SpeakerAssignments?,
                book: PersonaBook, voices: MeetingVoices?) {
        self.init(transcript: transcript, assignments: assignments, book: book,
                  baseNames: MeetingTranscript.baseNames(meeting),
                  voiceNames: LineVoices(transcript: transcript, voices: voices).names,
                  voicePersonas: RosterMatcher.lines(of: meeting, transcript: transcript, voices: voices, book: book),
                  present: Roster.people(of: meeting, in: book))
    }

    /// Fails on the first skipped tag.
    /// - Throws: The first of ``problems``.
    public func validate() throws {
        if let first = problems.first { throw first }
    }
}

/// Renders a meeting's `transcript.md` with persona names. Shared by the
/// pipeline and by tagging, so both write the same bytes.
public enum MeetingTranscript {
    /// Track names that come from the meeting itself: the single calendar
    /// attendee names the other track (as before personas).
    /// - Parameter meeting: The meeting.
    /// - Returns: The names.
    public static func baseNames(_ meeting: Meeting) -> [Speaker: String] {
        var names: [Speaker: String] = [:]
        if let attendees = meeting.attendees, attendees.count == 1 { names[.others] = attendees[0] }
        return names
    }

    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - transcript: Its segments.
    ///   - assignments: Its speaker tags, if any.
    ///   - book: All personas.
    ///   - voices: Its `voices.json`, if any; untagged lines show their voice.
    ///   - timeZone: For the date line.
    /// - Returns: The Markdown. Identical to the pre-persona rendering for an
    ///   untagged, undiarised meeting while the user persona is called "Me".
    public static func markdown(meeting: Meeting, transcript: [TranscriptSegment], assignments: SpeakerAssignments?,
                                book: PersonaBook, voices: MeetingVoices? = nil, timeZone: TimeZone) -> String {
        let attr = SpeakerAttribution(meeting: meeting, transcript: transcript, assignments: assignments,
                                      book: book, voices: voices)
        return TranscriptRenderer.markdown(title: meeting.title, date: meeting.createdAt, segments: transcript,
                                           lineNames: attr.names, timeZone: timeZone)
    }
}

extension TranscriptPresentation {
    /// Rows with one name per segment, from ``SpeakerAttribution/names``.
    /// - Parameters:
    ///   - segments: The transcript.
    ///   - notes: The notes; Marks become rows.
    ///   - lineNames: One name per segment; missing names fall back to the label.
    ///   - query: As in `rows(segments:notes:names:query:)`.
    /// - Returns: The rows, in the same order as the per-track version.
    public static func rows(segments: [TranscriptSegment], notes: [NoteLine], lineNames: [String],
                            query: String = "") -> [TranscriptRow] {
        // Reuse the per-track ordering and filtering, then put the line names in.
        let base = rows(segments: segments, notes: notes, names: [:], query: "")
        let named: [TranscriptRow] = base.map { row in
            guard case let .segment(i, s, _) = row else { return row }
            return .segment(index: i, segment: s, speakerName: i < lineNames.count ? lineNames[i] : s.speaker.label)
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return named }
        return named.filter { row in
            switch row {
            case .segment(_, let s, let name): return contains(s.text, q) || contains(name, q)
            case .mark(_, let text): return contains(text, q) || contains("Marker", q)
            }
        }
    }
}
