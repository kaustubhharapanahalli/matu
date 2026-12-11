import Foundation

/// One voice sample of a person, as People lists it.
public struct VoiceSampleRow: Hashable, Sendable {
    /// The meeting the sample came from.
    public let meetingID: String
    /// The first transcript line of the tagged voice in that meeting.
    public let segmentIndex: Int
    /// The meeting, or `nil` when it is no longer in the library.
    public let meeting: Meeting?
    /// Cosine similarity of this sample to the mean of the person's other
    /// samples; `nil` when there are too few samples to compare.
    public let fit: Float?
    /// `true` when this sample sounds unlike the person's other samples.
    public let isOdd: Bool
}

/// Finding and removing voice samples that were learnt from the wrong person.
///
/// Why it exists: a sample is made from a tag, and a wrong tag (a "Sounds
/// like" accepted too quickly, or two people the voice model heard as one)
/// teaches Matu the wrong voice. Every later suggestion for that person is
/// then pulled towards someone else. People showed only a count, so there was
/// no way to find the bad sample, and removing it from the book alone did not
/// last: saving that meeting's tags again made it again. This type lists the
/// samples, flags the one that does not fit, and untags the voice it came
/// from so the sample stays gone.
public enum VoiceSampleReview {
    /// The fewest samples (signature recordings included) at which an odd
    /// one out can be named. With two that disagree, either could be wrong.
    public static let minimumToCompare = 3
    /// How far below the person's typical fit a sample must be to be flagged
    /// (unverified: chosen, not measured on real voices).
    public static let oddGap: Float = 0.2

    /// The person's samples from meetings, odd ones first, then by meeting,
    /// newest first; samples whose meeting is gone come last.
    ///
    /// Each sample is compared with the mean of all the person's *other*
    /// samples of the same model, signature recordings included. A sample is
    /// odd when its similarity is more than ``oddGap`` below the median.
    /// - Parameters:
    ///   - persona: The person.
    ///   - meetings: The library's meetings, in any order.
    /// - Returns: One row per meeting sample; signature recordings are
    ///   compared but not listed, since Me has its own section for them.
    ///   The order does not depend on the order of either input.
    public static func rows(_ persona: Persona, meetings: [Meeting]) -> [VoiceSampleRow] {
        let samples = persona.voiceSamples.sorted {
            ($0.meetingID, $0.segmentIndex) < ($1.meetingID, $1.segmentIndex)
        }
        let fits = fits(samples.map(\.embedding))
        let odd = oddMask(fits)
        let byID = Dictionary(meetings.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.id <= b.id ? a : b })
        var rows: [VoiceSampleRow] = []
        for (i, s) in samples.enumerated() where !VoiceSignature.isSignature(s) {
            rows.append(VoiceSampleRow(meetingID: s.meetingID, segmentIndex: s.segmentIndex,
                                       meeting: byID[s.meetingID], fit: fits[i], isOdd: odd[i]))
        }
        return rows.sorted { a, b in
            if a.isOdd != b.isOdd { return a.isOdd }
            switch (a.meeting, b.meeting) {
            case let (x?, y?) where x.createdAt != y.createdAt: return x.createdAt > y.createdAt
            case (.some, nil): return true
            case (nil, .some): return false
            default: return (a.meetingID, a.segmentIndex) > (b.meetingID, b.segmentIndex)
            }
        }
    }

    /// The book with every voice sample of one person removed.
    ///
    /// Tags in meetings are left as they are, so saving a meeting's tags
    /// again learns from that meeting again: that is the user tagging, not
    /// Matu remembering. An unknown id returns `book` unchanged.
    public static func forgetting(_ personaID: String, in book: PersonaBook) -> PersonaBook {
        guard var p = book.persona(personaID), !p.voiceSamples.isEmpty else { return book }
        p.voiceSamples = []
        var out = book
        out.replace(p)
        return out
    }

    /// The book with one sample of one person removed.
    public static func removing(meetingID: String, segmentIndex: Int, from personaID: String,
                                in book: PersonaBook) -> PersonaBook {
        guard var p = book.persona(personaID) else { return book }
        p.voiceSamples.removeAll { $0.meetingID == meetingID && $0.segmentIndex == segmentIndex }
        var out = book
        out.replace(p)
        return out
    }

    /// The meeting's tags with one voice no longer tagged as `personaID`.
    ///
    /// The voice's line tags naming the person are removed. A track tag
    /// naming the person is removed only when that voice is the track's only
    /// one: only then did it give a sample, and over several voices it is
    /// what names the others.
    /// - Parameters:
    ///   - personaID: The person the voice is not.
    ///   - line: A line of the voice (a sample's ``VoiceSample/segmentIndex``).
    ///   - assignments: The meeting's tags.
    ///   - transcript: Its transcript.
    ///   - voices: Its `voices.json`.
    /// - Returns: The new tags, or `nil` when `line` has no voice (the
    ///   transcript changed, or the line is outside it).
    public static func untagging(_ personaID: String, voiceOfLine line: Int, in assignments: SpeakerAssignments,
                                 transcript: [TranscriptSegment], voices: MeetingVoices?) -> SpeakerAssignments? {
        let lineVoices = LineVoices(transcript: transcript, voices: voices)
        guard let key = lineVoices.voice(ofLine: line) else { return nil }
        var out = assignments
        let mine = lineVoices.lines(of: key).filter { assignments.personaID(forLine: $0) == personaID }
        try? out.assign(lines: mine, to: nil, in: transcript)
        let clusters = Set((voices?.turns(on: key.track) ?? []).map(\.cluster))
        if out.tracks[key.track] == personaID, clusters == [key.cluster] {
            out.assignTrack(key.track, to: nil)
        }
        return out
    }

    /// Which of `samples` sound unlike the rest, in the order given: the
    /// same rule People uses for **Doesn't sound like the others**.
    /// - Parameter samples: One person's samples, in any order.
    /// - Returns: One flag per sample; all `false` with fewer than
    ///   ``minimumToCompare`` comparable samples.
    public static func oddMask(_ samples: [VoiceSample]) -> [Bool] {
        oddMask(fits(samples.map(\.embedding)))
    }

    /// The odd flags for already computed fits: below the median by more
    /// than ``oddGap``.
    static func oddMask(_ fits: [Float?]) -> [Bool] {
        let typical = median(fits.compactMap { $0 })
        return fits.map { f in f.flatMap { f in typical.map { f < $0 - oddGap } } ?? false }
    }

    /// Leave-one-out similarity of each embedding to the mean of the others
    /// of its model and length, in the order given; `nil` for each when fewer
    /// than ``minimumToCompare`` share its model and length.
    static func fits(_ embeddings: [VoiceEmbedding]) -> [Float?] {
        embeddings.indices.map { j in
            let s = embeddings[j]
            let others = embeddings.indices.filter {
                $0 != j && embeddings[$0].model == s.model && embeddings[$0].vector.count == s.vector.count
            }.map { embeddings[$0] }
            guard others.count + 1 >= minimumToCompare, let probe = VoiceMatcher.unit(s.vector) else {
                return nil
            }
            var sum = [Float](repeating: 0, count: probe.count)
            for o in others { if let u = VoiceMatcher.unit(o.vector) { for i in u.indices { sum[i] += u[i] } } }
            guard let mean = VoiceMatcher.unit(sum) else { return nil }
            return VoiceMatcher.dot(probe, mean)
        }
    }

    static func median(_ xs: [Float]) -> Float? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

extension VoiceEnrolment {
    /// The book with this meeting's samples that no tag supports any more
    /// removed, and nothing added.
    ///
    /// Why: with Recognise voices off, saving tags used to leave the book
    /// alone, so re-tagging a voice from Priya to Sam left Priya with a
    /// sample of Sam's voice. Removing needs no voice model, so it happens
    /// whatever the setting; learning a new sample waits for the setting.
    ///
    /// A sample is kept when the same person is still tagged on the same
    /// voice, judged by voice rather than by line, so tagging one more line of
    /// a voice keeps its sample.
    /// - Parameters:
    ///   - meetingID: The meeting.
    ///   - transcript: Its segments.
    ///   - assignments: The tags being saved.
    ///   - voices: Its `voices.json`; `nil` returns `book` unchanged.
    ///   - book: The persona book.
    public static func pruneMeeting(_ meetingID: String, transcript: [TranscriptSegment],
                                    assignments: SpeakerAssignments, voices: MeetingVoices?,
                                    book: PersonaBook) -> PersonaBook {
        guard let voices else { return book }
        let lineVoices = LineVoices(transcript: transcript, voices: voices)
        let rebuilt = enrolMeeting(meetingID, transcript: transcript, assignments: assignments,
                                   voices: voices, book: book).book
        var out = book
        for p in book.personas where p.voiceSamples.contains(where: { $0.meetingID == meetingID }) {
            let still = Set((rebuilt.persona(p.id)?.voiceSamples ?? [])
                .filter { $0.meetingID == meetingID }
                .compactMap { lineVoices.voice(ofLine: $0.segmentIndex) })
            var q = p
            q.voiceSamples.removeAll { s in
                s.meetingID == meetingID && !(lineVoices.voice(ofLine: s.segmentIndex).map(still.contains) ?? false)
            }
            if q != p { out.replace(q) }
        }
        return out
    }
}

extension PersonaDirectory {
    /// "Not this person": the voice a sample came from is untagged as
    /// `personaID` in its meeting, and the tags are saved, which removes the
    /// sample and keeps it from coming back.
    ///
    /// When the meeting, its transcript or its voices are gone, or the
    /// sample's line no longer has a voice, the sample is removed from the
    /// book directly; there is no tag left that could make it again.
    /// - Parameters:
    ///   - personaID: The person the sample is not.
    ///   - sample: The sample.
    ///   - enrolVoices: The Recognise voices setting, passed to the save.
    /// - Throws: Store errors from reading or writing.
    public func notThisPerson(_ personaID: String, sample: VoiceSample, enrolVoices: Bool) throws {
        let id = sample.meetingID
        if (try? store.load(id: id)) != nil,
           let transcript = try? store.loadTranscript(id: id),
           let voices = try? store.loadVoices(id: id),
           let next = VoiceSampleReview.untagging(personaID, voiceOfLine: sample.segmentIndex,
                                                  in: (try? store.loadSpeakerAssignments(id: id)) ?? SpeakerAssignments(),
                                                  transcript: transcript, voices: voices) {
            try saveAssignments(next, meetingID: id, enrolVoices: enrolVoices)
            // The save rebuilds or prunes this meeting; make sure this one is gone.
            let book = try personaStore.load()
            let out = VoiceSampleReview.removing(meetingID: id, segmentIndex: sample.segmentIndex,
                                                 from: personaID, in: book)
            if out != book { try personaStore.save(out) }
            return
        }
        let book = try personaStore.load()
        try personaStore.save(VoiceSampleReview.removing(meetingID: id, segmentIndex: sample.segmentIndex,
                                                         from: personaID, in: book))
    }
}
