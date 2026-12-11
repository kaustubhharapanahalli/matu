import Foundation

/// How well the persona book tells people apart, measured on its own samples.
///
/// Why it exists: the matcher's threshold, its margin and the odd-sample
/// rule were chosen, not measured. This check takes each sample out in turn,
/// asks the matcher who it sounds like among everyone (with that sample
/// gone), and counts how often the answer is the person it was tagged as.
/// It runs on the user's own book, on their Mac; it is how a change to the
/// matching rules can be judged on real voices rather than on guesses.
///
/// A sample counts as:
/// - **right** when the matcher names the person it was tagged as;
/// - **wrong** when it names someone else, which is either a wrong tag or
///   two people who sound alike (see ``Report/misfits``);
/// - **unsure** when it names nobody (below the threshold, or two people
///   within the margin).
public enum VoiceSeparation {
    /// Counts of one way of matching.
    public struct Tally: Hashable, Sendable {
        public var right = 0
        public var wrong = 0
        public var unsure = 0
        /// All samples checked.
        public var total: Int { right + wrong + unsure }

        public init(right: Int = 0, wrong: Int = 0, unsure: Int = 0) {
            self.right = right
            self.wrong = wrong
            self.unsure = unsure
        }
    }

    /// A sample the matcher, with odd samples left out, gives to someone else.
    public struct Misfit: Hashable, Sendable {
        /// The person the sample is tagged as.
        public var personaID: String
        public var meetingID: String
        public var segmentIndex: Int
        /// The person it sounds like instead.
        public var soundsLike: String

        public init(personaID: String, meetingID: String, segmentIndex: Int, soundsLike: String) {
            self.personaID = personaID
            self.meetingID = meetingID
            self.segmentIndex = segmentIndex
            self.soundsLike = soundsLike
        }
    }

    /// How alike two people's voices are.
    public struct Pair: Hashable, Sendable {
        /// The two persona ids, `a < b`.
        public var a: String
        public var b: String
        /// Cosine similarity of their voices (odd samples left out), −1…1.
        public var similarity: Float
    }

    /// The result of ``check(_:matcher:)``.
    public struct Report: Hashable, Sendable {
        /// People with at least two samples, whose samples were checked.
        public var people: Int
        /// With every sample counted towards a voice.
        public var plain: Tally
        /// With odd samples left out (what Matu uses).
        public var trimmed: Tally
        /// The samples the trimmed matcher gives to someone else.
        public var misfits: [Misfit]
        /// Every pair of people with voices of one model, most alike first.
        public var closestPairs: [Pair]
    }

    /// Checks every sample of every person with two samples or more.
    /// - Parameters:
    ///   - book: The persona book.
    ///   - matcher: The threshold and margin; its ``VoiceMatcher/trimming``
    ///     is ignored, since both ways are counted.
    /// - Returns: The report; the order of `book.personas` does not matter.
    public static func check(_ book: PersonaBook, matcher: VoiceMatcher = RosterMatcher.defaultMatcher) -> Report {
        let people = book.personas.sorted { $0.id < $1.id }
        var plainMatcher = matcher, trimmedMatcher = matcher
        plainMatcher.trimming = false
        trimmedMatcher.trimming = true
        var plain = Tally(), trimmed = Tally(), misfits: [Misfit] = []
        var checked = 0
        for p in people where p.voiceSamples.count >= 2 {
            checked += 1
            let samples = p.voiceSamples.sorted { ($0.meetingID, $0.segmentIndex) < ($1.meetingID, $1.segmentIndex) }
            for s in samples {
                var without = p
                without.voiceSamples.removeAll { $0.meetingID == s.meetingID && $0.segmentIndex == s.segmentIndex }
                let candidates = people.map { $0.id == p.id ? without : $0 }
                count(try? plainMatcher.match(s.embedding, among: candidates), p.id, into: &plain)
                let t = try? trimmedMatcher.match(s.embedding, among: candidates)
                count(t, p.id, into: &trimmed)
                if let t, t.personaID != p.id {
                    misfits.append(Misfit(personaID: p.id, meetingID: s.meetingID, segmentIndex: s.segmentIndex,
                                          soundsLike: t.personaID))
                }
            }
        }
        return Report(people: checked, plain: plain, trimmed: trimmed, misfits: misfits,
                      closestPairs: pairs(people))
    }

    private static func count(_ m: VoiceMatch?, _ id: String, into t: inout Tally) {
        guard let m else { t.unsure += 1; return }
        if m.personaID == id { t.right += 1 } else { t.wrong += 1 }
    }

    /// Similarity of each two people's trimmed voices, most alike first.
    static func pairs(_ people: [Persona]) -> [Pair] {
        var out: [Pair] = []
        for (i, a) in people.enumerated() {
            guard let e = a.voiceSamples.first?.embedding,
                  let va = VoiceMatcher.voice(of: a, model: e.model, dimension: e.vector.count) else { continue }
            for b in people[(i + 1)...] {
                guard let vb = VoiceMatcher.voice(of: b, model: e.model, dimension: e.vector.count) else { continue }
                out.append(Pair(a: a.id, b: b.id, similarity: VoiceMatcher.dot(va, vb)))
            }
        }
        return out.sorted { $0.similarity != $1.similarity ? $0.similarity > $1.similarity : ($0.a, $0.b) < ($1.a, $1.b) }
    }
}
