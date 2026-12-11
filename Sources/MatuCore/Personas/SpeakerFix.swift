import Foundation

/// Fixing who said something from the transcript itself, by clicking the
/// speaker name above a line.
///
/// Why it exists: the "Tag who spoke" sheet is the only other way to correct
/// a speaker, and it is a separate place to find. The design review asked for
/// the fix where the mistake is seen. This type decides which lines a click
/// covers and which names to offer; saving goes through
/// ``SpeakerAssignments/assign(lines:to:in:)`` as the sheet does.
public enum SpeakerFix {
    /// The names offered for a line: the people present first, then everyone
    /// else in People.
    public struct Choices: Hashable, Sendable {
        /// People marked present, in the meeting's order.
        public let present: [Persona]
        /// Everyone else in the book, by name then id.
        public let others: [Persona]
    }

    /// The transcript lines under one speaker label: the labelled line and
    /// every unlabelled line after it, up to the next label. Marks are passed
    /// over, since they belong to no speaker.
    /// - Parameters:
    ///   - index: The transcript index of the labelled line.
    ///   - lines: The lines as drawn (``Screenplay/lines(_:filtered:)``).
    /// - Returns: Transcript indices, in order; empty when `index` is not a
    ///   labelled line.
    public static func run(startingAt index: Int, in lines: [ScreenplayLine]) -> [Int] {
        guard let start = lines.firstIndex(where: {
            if case let .speech(i, _, speaker, _, _) = $0 { return i == index && speaker != nil }
            return false
        }) else { return [] }
        var out = [index]
        for line in lines[(start + 1)...] {
            guard case let .speech(i, _, speaker, _, _) = line else { continue }
            if speaker != nil { break }
            out.append(i)
        }
        return out
    }

    /// Every line in the same voice as one line.
    ///
    /// With voices, that is the same voice cluster on the same track. Without
    /// them, it is the same track shown under the same name, which is the
    /// best Matu can tell.
    /// - Parameters:
    ///   - index: A transcript index.
    ///   - transcript: The meeting's segments.
    ///   - voices: The voice of each line.
    ///   - names: The name shown for each line, by index.
    /// - Returns: Transcript indices in order; empty for an index outside the
    ///   transcript.
    public static func sameVoice(as index: Int, transcript: [TranscriptSegment], voices: LineVoices,
                                 names: [String]) -> [Int] {
        guard transcript.indices.contains(index) else { return [] }
        if let key = voices.voice(ofLine: index) { return voices.lines(of: key) }
        let track = transcript[index].speaker
        let name = names.indices.contains(index) ? names[index] : nil
        return transcript.indices.filter { i in
            transcript[i].speaker == track && voices.voice(ofLine: i) == nil
                && (names.indices.contains(i) ? names[i] : nil) == name
        }
    }

    /// The names to offer, people present first.
    /// - Parameters:
    ///   - present: ``Meeting/present`` ids; unknown and repeated ids are skipped.
    ///   - book: The persona book.
    /// - Returns: Deterministic choices.
    public static func choices(present: [String], book: PersonaBook) -> Choices {
        var seen = Set<String>()
        let here = present.compactMap { id -> Persona? in
            guard seen.insert(id).inserted else { return nil }
            return book.persona(id)
        }
        let ids = Set(here.map(\.id))
        let rest = book.personas.filter { !ids.contains($0.id) }.sorted {
            let a = PersonaBook.nameKey($0.name), b = PersonaBook.nameKey($1.name)
            return a != b ? a < b : $0.id < $1.id
        }
        return Choices(present: here, others: rest)
    }
}

/// Whether Matu can tell the voices on a track apart.
public enum VoiceRecognition: Hashable, Sendable {
    /// Recognise voices is on and its models are downloaded.
    case on
    /// The models are downloaded but the setting is off.
    case off
    /// The models are not downloaded, whatever the setting says.
    case notDownloaded

    /// - Parameters:
    ///   - enabled: The Recognise voices setting.
    ///   - installed: Whether the voice models are on this Mac.
    public static func of(enabled: Bool, installed: Bool) -> VoiceRecognition {
        guard installed else { return .notDownloaded }
        return enabled ? .on : .off
    }
}

/// The wording of "Who was here?".
///
/// Why: the window used to promise that Matu "listens for that many voices"
/// even when Recognise voices was off, which it then did not do. The text now
/// follows the setting.
public enum RosterPrompt {
    /// The buttons at the foot of the window.
    public struct Buttons: Hashable, Sendable {
        /// The default button.
        public let primary: String
        /// A second button that also processes the meeting again, if offered.
        public let reprocess: String?
    }

    /// The line under the title.
    public static func explanation(_ v: VoiceRecognition) -> String {
        switch v {
        case .on:
            return "Tick everyone who was there. Matu listens for that many voices and uses these names in the summary."
        case .off, .notDownloaded:
            return "Tick everyone who was there. Matu uses these names in the summary. "
                + "Voices on the call are not told apart, because Recognise voices is off."
        }
    }

    /// The button that makes voices work, or `nil` when they already do.
    public static func setupTitle(_ v: VoiceRecognition) -> String? {
        switch v {
        case .on: return nil
        case .off: return "Turn on Recognise voices"
        case .notDownloaded: return "Set up voice recognition (22 MB)"
        }
    }

    /// After a recording, one Confirm lets processing go on. From the library,
    /// Save only changes names, and processing again is a separate choice.
    public static func buttons(afterRecording: Bool) -> Buttons {
        afterRecording ? Buttons(primary: "Confirm", reprocess: nil)
            : Buttons(primary: "Save", reprocess: "Save and process again")
    }
}

/// What People shows about one person: how well Matu knows their voice, and
/// the meetings they were at.
///
/// Why: People used to show only "N voice samples", which said nothing about
/// whether Matu would recognise someone. The design review asked for what
/// Matu has learnt, in plain facts rather than scores.
public struct PersonVoiceCard: Hashable, Sendable {
    /// Voice samples kept for this person.
    public let samples: Int
    /// The newest meeting a sample came from, if it is still in the library.
    public let lastHeard: Meeting?
    /// Meetings where the person was ticked as present, newest first.
    public let attended: [Meeting]

    /// - Parameters:
    ///   - persona: The person.
    ///   - meetings: The library's meetings, in any order.
    /// - Returns: A card whose order does not depend on the input order:
    ///   newest first, ties broken by id.
    public static func of(_ persona: Persona, meetings: [Meeting]) -> PersonVoiceCard {
        let newestFirst = meetings.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }
        let sampled = Set(persona.voiceSamples.map(\.meetingID))
        return PersonVoiceCard(samples: persona.voiceSamples.count,
                               lastHeard: newestFirst.first { sampled.contains($0.id) },
                               attended: newestFirst.filter { $0.present?.contains(persona.id) ?? false })
    }

    /// The line under a name in People's list.
    ///
    /// Why: the design lets the list say who Matu can recognise without
    /// opening each person: "Advisor · voice learnt", or "Not learnt yet"
    /// when there is nothing else to say.
    /// - Parameter persona: The person.
    /// - Returns: The role (or "You" for Me), then "voice learnt" if there
    ///   are samples; "Not learnt yet" when neither applies.
    public static func listSubtitle(_ persona: Persona) -> String {
        let parts = [persona.role ?? (persona.isMe ? "You" : nil),
                     persona.voiceSamples.isEmpty ? nil : "voice learnt"].compactMap { $0 }
        return parts.isEmpty ? "Not learnt yet" : parts.joined(separator: " · ")
    }

    /// The "Voices learnt" line in Settings.
    ///
    /// Why: the design shows, without opening People, whose voices Matu
    /// knows: "Priya Raman: 4 samples · Sam Lee: not learnt yet".
    /// - Parameter personas: The book's people, in book order.
    /// - Returns: Each person with samples, then the one person without, by
    ///   name; or "N people not learnt yet" when several have none.
    public static func learntSummary(_ personas: [Persona]) -> String {
        guard !personas.isEmpty else { return "Nobody in People yet" }
        var parts = personas.filter { !$0.voiceSamples.isEmpty }.map {
            "\($0.name): \($0.voiceSamples.count) \($0.voiceSamples.count == 1 ? "sample" : "samples")"
        }
        let none = personas.filter { $0.voiceSamples.isEmpty }
        if none.count == 1 { parts.append("\(none[0].name): not learnt yet") }
        if none.count > 1 { parts.append("\(none.count) people not learnt yet") }
        return parts.joined(separator: " · ")
    }

    /// "Last heard Tue 9 Dec, in Weekly research sync", or `nil` when no
    /// meeting with a sample is in the library.
    /// - Parameter timeZone: The zone the date is shown in.
    public func lastHeardLine(timeZone: TimeZone) -> String? {
        guard let m = lastHeard else { return nil }
        let c = TimeDisplay.calendar(timeZone).dateComponents([.weekday, .day, .month], from: m.createdAt)
        let day = "\(TimeDisplay.weekdayNames[(c.weekday ?? 1) - 1]) \(c.day ?? 0) \(TimeDisplay.monthNames[(c.month ?? 1) - 1])"
        return "Last heard \(day), in \(m.title)"
    }
}

/// The stretch of a meeting's audio that People plays to let you hear how a
/// person sounds.
///
/// Why: a count of voice samples does not tell you whether Matu learnt the
/// right voice. Hearing one of the tagged lines does, and catches a sample
/// tagged to the wrong person. Matu keeps no separate audio for a sample;
/// a sample names a meeting and a transcript line, so the clip is that line
/// in the meeting's own recording.
public struct VoiceClip: Hashable, Sendable {
    /// The longest clip played, in seconds.
    public static let maxLength: Double = 8

    /// The meeting whose audio is played.
    public let meetingID: String
    /// Seconds from the start of the meeting.
    public let start: Double
    /// Seconds from the start of the meeting; at most ``maxLength`` after `start`.
    public let end: Double
    /// The track to hear: the line's own track, or both for a room recording.
    public let track: PlaybackTrack

    /// Creates a clip.
    public init(meetingID: String, start: Double, end: Double, track: PlaybackTrack) {
        self.meetingID = meetingID
        self.start = start
        self.end = end
        self.track = track
    }

    /// Picks the clip to play for a person.
    ///
    /// The newest meeting that has a sample, its audio and its transcript
    /// wins. Within it, the longest sampled line is played, the earlier line
    /// on a tie, cut to ``maxLength``.
    /// - Parameters:
    ///   - persona: The person.
    ///   - meetings: The library's meetings, in any order.
    ///   - transcript: A meeting's transcript by id, or `nil` if it has none.
    ///   - hasAudio: Whether a meeting's audio is still kept.
    /// - Returns: The clip, or `nil` when no sample can be played.
    public static func pick(_ persona: Persona, meetings: [Meeting],
                            transcript: (String) -> [TranscriptSegment]?,
                            hasAudio: (String) -> Bool) -> VoiceClip? {
        let newestFirst = meetings.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }
        for m in newestFirst {
            let indices = Set(persona.voiceSamples.filter { $0.meetingID == m.id }.map(\.segmentIndex)).sorted()
            guard !indices.isEmpty, hasAudio(m.id), let segs = transcript(m.id) else { continue }
            var best: TranscriptSegment?
            for i in indices where segs.indices.contains(i) {
                let s = segs[i]
                guard s.end > s.start else { continue }
                if best.map({ s.end - s.start > $0.end - $0.start }) ?? true { best = s }
            }
            guard let s = best else { continue }
            let track: PlaybackTrack = switch s.speaker {
            case .me: .me
            case .others: .others
            case .room: .both
            }
            return VoiceClip(meetingID: m.id, start: s.start, end: min(s.end, s.start + maxLength), track: track)
        }
        return nil
    }
}
