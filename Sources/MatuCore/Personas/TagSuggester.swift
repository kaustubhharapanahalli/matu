import Foundation

// Tag suggestions. Everything here is
// a proposal the user accepts or ignores; nothing writes speakers.json.

/// A persona proposed for a whole track.
public struct TrackSuggestion: Hashable, Sendable {
    /// Why the persona was proposed.
    public enum Reason: Hashable, Sendable {
        /// An earlier meeting from the same calendar event tagged this track so.
        case sameEvent(meetingID: String)
        /// An earlier meeting with the same title tagged this track so.
        case sameTitle(meetingID: String)
        /// The calendar event's only other attendee on a call.
        case attendee
    }

    /// The track to tag.
    public var track: Speaker
    /// The proposed persona's id.
    public var personaID: String
    /// The persona's current name.
    public var name: String
    /// Why the persona was proposed.
    public var reason: Reason

    /// Creates a suggestion.
    public init(track: Speaker, personaID: String, name: String, reason: Reason) {
        self.track = track
        self.personaID = personaID
        self.name = name
        self.reason = reason
    }
}

/// A calendar attendee, with the persona of the same name if there is one.
public struct PersonSuggestion: Hashable, Sendable {
    /// The attendee's name as the calendar gave it.
    public var name: String
    /// The matching persona, or `nil` to offer "Create persona".
    public var personaID: String?

    /// Creates a suggestion.
    public init(name: String, personaID: String?) {
        self.name = name
        self.personaID = personaID
    }
}

/// The suggestions for one meeting.
public struct TagSuggestions: Hashable, Sendable {
    /// At most one per untagged track, in track order.
    public var tracks: [TrackSuggestion]
    /// Calendar attendees in calendar order, de-duplicated by name.
    public var people: [PersonSuggestion]
    /// Voices that sound like a persona, in voice-label order.
    public var voices: [VoiceSuggestion]

    /// Creates the suggestions. `voices` defaults to none.
    public init(tracks: [TrackSuggestion], people: [PersonSuggestion], voices: [VoiceSuggestion] = []) {
        self.tracks = tracks
        self.people = people
        self.voices = voices
    }

    /// `assignments` with one suggestion accepted. Only called when the user
    /// accepts it.
    public func applying(_ s: TrackSuggestion, to assignments: SpeakerAssignments) -> SpeakerAssignments {
        var a = assignments
        a.assignTrack(s.track, to: s.personaID)
        return a
    }

    /// `assignments` with one voice suggestion accepted: the voice's untagged
    /// lines are tagged with the persona. Only called when the user accepts it.
    /// - Throws: ``PersonaError/lineOutOfRange(index:count:)`` when the
    ///   suggestion was made for another transcript.
    public func applying(_ s: VoiceSuggestion, to assignments: SpeakerAssignments,
                         transcript: [TranscriptSegment]) throws -> SpeakerAssignments {
        var a = assignments
        try a.assign(lines: s.lines, to: s.personaID, in: transcript)
        return a
    }
}

/// Proposes personas for a meeting's tracks from its calendar event and from
/// how earlier meetings were tagged.
public enum TagSuggester {
    /// The suggestions for `meeting`.
    ///
    /// For each track that has lines and no tag, the first source that gives
    /// a persona still in `book` wins: the newest earlier meeting from the
    /// same calendar event, then the newest earlier meeting with the same
    /// title (ignoring case, accents and spacing), then — for the Others
    /// track of a call with exactly one attendee — that attendee's persona.
    /// The Me track is never suggested (it is Me by default).
    ///
    /// - Parameters:
    ///   - meeting: The meeting being tagged.
    ///   - transcript: Its transcript, to know which tracks have lines.
    ///   - current: Its tags now, if any.
    ///   - book: The persona book.
    ///   - history: Tagged meetings, in any order (``PersonaDirectory/history()``).
    ///   - voices: Its `voices.json`, for voice suggestions; `nil` gives none.
    /// - Returns: Deterministic suggestions; the order of `history` does not matter.
    public static func suggestions(for meeting: Meeting, transcript: [TranscriptSegment], current: SpeakerAssignments?,
                                   book: PersonaBook, history: [TaggedMeeting],
                                   voices: MeetingVoices? = nil) -> TagSuggestions {
        let earlier = history.filter { $0.meeting.id != meeting.id }.sorted {
            $0.meeting.createdAt != $1.meeting.createdAt ? $0.meeting.createdAt > $1.meeting.createdAt
                : $0.meeting.id > $1.meeting.id
        }
        let titleKey = PersonaBook.nameKey(meeting.title)
        let people = attendees(meeting, book)
        var tracks: [TrackSuggestion] = []
        let spoken = Set(transcript.map(\.speaker))
        for track in Speaker.allCases where track != .me && spoken.contains(track) && current?.tracks[track] == nil {
            func known(_ id: String?) -> Persona? { id.flatMap { book.persona($0) } }
            if let id = meeting.calendarEventID,
               let hit = earlier.first(where: { $0.meeting.calendarEventID == id && known($0.assignments.tracks[track]) != nil }),
               let p = known(hit.assignments.tracks[track]) {
                tracks.append(TrackSuggestion(track: track, personaID: p.id, name: p.name,
                                              reason: .sameEvent(meetingID: hit.meeting.id)))
            } else if !titleKey.isEmpty,
                      let hit = earlier.first(where: { PersonaBook.nameKey($0.meeting.title) == titleKey
                                                       && known($0.assignments.tracks[track]) != nil }),
                      let p = known(hit.assignments.tracks[track]) {
                tracks.append(TrackSuggestion(track: track, personaID: p.id, name: p.name,
                                              reason: .sameTitle(meetingID: hit.meeting.id)))
            } else if track == .others, meeting.mode == .call, people.count == 1, let p = known(people[0].personaID) {
                tracks.append(TrackSuggestion(track: track, personaID: p.id, name: p.name, reason: .attendee))
            }
        }
        return TagSuggestions(tracks: tracks, people: people,
                              voices: voiceSuggestions(transcript: transcript, current: current, book: book,
                                                       voices: voices, present: meeting.present))
    }

    static func attendees(_ meeting: Meeting, _ book: PersonaBook) -> [PersonSuggestion] {
        var seen: Set<String> = [], out: [PersonSuggestion] = []
        for raw in meeting.attendees ?? [] {
            let name = PersonaBook.oneLine(raw)
            let key = PersonaBook.nameKey(name)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            out.append(PersonSuggestion(name: name, personaID: book.persona(named: name)?.id))
        }
        return out
    }
}
