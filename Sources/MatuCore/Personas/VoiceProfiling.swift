import Foundation

// The voice-matching seam: voice is a port, not a model. No
// embedding model ships inside Matu: `FluidVoiceProfiler` in
// MatuPlatform downloads one only when asked. This file defines
// the port that adapter implements and the pure matching and enrolment logic
// around it.

/// A fixed-length voice embedding produced by one speaker-embedding model.
///
/// Embeddings from different models (or different versions of one model) are
/// not comparable, so each carries the id of the model that made it.
public struct VoiceEmbedding: Codable, Hashable, Sendable {
    /// The embedding model's id, e.g. `wespeaker-resnet34@1`.
    public var model: String
    /// The vector. Its length is fixed by the model.
    public var vector: [Float]

    /// Creates an embedding.
    public init(model: String, vector: [Float]) {
        self.model = model
        self.vector = vector
    }
}

/// One stretch of a track spoken by one (unknown) voice, with its embedding.
public struct SpeakerTurn: Codable, Hashable, Sendable {
    /// Seconds from the start of the track.
    public var start: Double
    /// Seconds from the start of the track.
    public var end: Double
    /// The voice this turn belongs to within its track: turns with the same
    /// cluster were judged to be the same speaker. Numbered from 0 in order
    /// of first appearance; the number means nothing across tracks or meetings.
    public var cluster: Int
    /// The embedding of this turn alone (not of its whole cluster).
    public var embedding: VoiceEmbedding

    /// Creates a turn.
    public init(start: Double, end: Double, cluster: Int, embedding: VoiceEmbedding) {
        self.start = start
        self.end = end
        self.cluster = cluster
        self.embedding = embedding
    }
}

/// An embedding kept on a persona, with where it came from.
public struct VoiceSample: Codable, Hashable, Sendable {
    /// The meeting the line was in.
    public var meetingID: String
    /// The tagged transcript line's index in that meeting.
    public var segmentIndex: Int
    /// The embedding of that line.
    public var embedding: VoiceEmbedding

    /// Creates a sample.
    public init(meetingID: String, segmentIndex: Int, embedding: VoiceEmbedding) {
        self.meetingID = meetingID
        self.segmentIndex = segmentIndex
        self.embedding = embedding
    }
}

/// Port: splits one audio track into speaker turns, groups the turns by
/// voice, and embeds each turn.
///
/// The adapter is `FluidVoiceProfiler` in MatuPlatform.
public protocol VoiceProfiling: Sendable {
    /// The id stored in every ``VoiceEmbedding`` this adapter makes.
    var modelID: String { get }
    /// The turns of `file`, in time order.
    /// - Parameters:
    ///   - file: One recorded track (`mic.caf` or `system.caf`).
    ///   - voices: How many voices the track holds: exact from the people
    ///     the user said were present, an upper bound from the calendar, or
    ///     unknown (see ``Roster/voiceCount(for:track:)``).
    /// - Returns: The turns; empty when the track holds no speech.
    /// - Throws: An adapter-specific error when the model is missing or the
    ///   audio cannot be read. Never an empty result in place of an error.
    func turns(in file: URL, voices: VoiceCount) async throws -> [SpeakerTurn]
}

/// A persona proposed for a turn. Never applied by itself.
public struct VoiceMatch: Hashable, Sendable {
    /// The proposed persona's id.
    public var personaID: String
    /// Cosine similarity of the turn to the persona's voice, −1…1.
    public var similarity: Float
    /// How far ahead of the next persona this one was.
    public var margin: Float

    /// Creates a match.
    public init(personaID: String, similarity: Float, margin: Float) {
        self.personaID = personaID
        self.similarity = similarity
        self.margin = margin
    }
}

/// Errors from voice matching and enrolment.
public enum VoiceMatchError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The threshold is not a number in −1…1, or the margin is not in 0…2.
    case invalidThreshold(threshold: Float, margin: Float)
    /// The embedding was made by another model than the persona's samples.
    case modelMismatch(expected: String, found: String)
    /// The embedding's length differs from the persona's samples.
    case dimensionMismatch(expected: Int, found: Int)
    /// The embedding is empty, all zeros, or holds a non-finite value.
    case invalidEmbedding

    /// A sentence for the user saying what went wrong.
    public var description: String {
        switch self {
        case .invalidThreshold(let t, let m):
            return "Voice matching needs a threshold between −1 and 1 and a margin between 0 and 2 (got \(t), \(m))."
        case .modelMismatch(let e, let f):
            return "This voice sample was made by \(f), but the person's samples were made by \(e); they cannot be compared."
        case .dimensionMismatch(let e, let f):
            return "This voice sample has \(f) numbers, but the person's samples have \(e)."
        case .invalidEmbedding:
            return "This voice sample is empty or not a valid embedding."
        }
    }
}

/// Matches voice embeddings to personas by cosine similarity.
///
/// A persona's voice is the mean of its unit-normalised samples, leaving out
/// any sample that sounds unlike the rest (``trimming``). A turn is
/// matched to the closest persona only when the similarity reaches
/// ``threshold`` *and* beats the second-closest persona by at least
/// ``margin``; two personas equally close never produce a match.
public struct VoiceMatcher: Hashable, Sendable {
    /// Lowest cosine similarity accepted.
    public var threshold: Float
    /// Lowest lead over the runner-up accepted. Must be above 0, so a tie
    /// never matches.
    public var margin: Float
    /// Leave a sample that sounds unlike the person's others out of their
    /// voice (the rule of ``VoiceSampleReview``). Why: one
    /// wrongly tagged sample of someone else pulled the person's voice
    /// towards that someone, so their voice was then suggested as this
    /// person. `false` only to measure the difference.
    public var trimming = true

    /// - Throws: ``VoiceMatchError/invalidThreshold(threshold:margin:)``
    ///   when `threshold` is outside −1…1 or `margin` is outside (0, 2].
    public init(threshold: Float = 0.7, margin: Float = 0.05) throws {
        guard threshold.isFinite, (-1...1).contains(threshold), margin.isFinite, margin > 0, margin <= 2 else {
            throw VoiceMatchError.invalidThreshold(threshold: threshold, margin: margin)
        }
        self.threshold = threshold
        self.margin = margin
    }

    /// The persona proposed for one turn.
    /// - Parameters:
    ///   - embedding: The turn's embedding.
    ///   - personas: Candidates; those without samples from the same model are skipped.
    /// - Returns: The match, or `nil` when no persona is close enough or the
    ///   best two are within ``margin`` of each other.
    /// - Throws: ``VoiceMatchError/invalidEmbedding`` for a zero, empty or
    ///   non-finite embedding.
    public func match(_ embedding: VoiceEmbedding, among personas: [Persona]) throws -> VoiceMatch? {
        guard let probe = Self.unit(embedding.vector) else { throw VoiceMatchError.invalidEmbedding }
        // Sorted by id so the result never depends on the order given.
        var scored: [(id: String, similarity: Float)] = []
        for persona in personas.sorted(by: { $0.id < $1.id }) {
            guard let voice = Self.voice(of: persona, model: embedding.model, dimension: probe.count,
                                         trimming: trimming) else { continue }
            scored.append((persona.id, Self.dot(probe, voice)))
        }
        scored.sort { $0.similarity != $1.similarity ? $0.similarity > $1.similarity : $0.id < $1.id }
        guard let best = scored.first, best.similarity >= threshold else { return nil }
        let lead = scored.count > 1 ? best.similarity - scored[1].similarity : best.similarity + 1
        guard lead >= margin else { return nil }
        return VoiceMatch(personaID: best.id, similarity: best.similarity, margin: lead)
    }

    /// Cosine similarity of two vectors of the same length.
    /// - Returns: −1…1, or 0 when either vector is zero or the lengths differ.
    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, let ua = unit(a), let ub = unit(b) else { return 0 }
        return dot(ua, ub)
    }

    /// The mean of a persona's unit-normalised samples from `model`, itself
    /// normalised; `nil` when it has none of that model and length. With
    /// `trimming`, samples that sound unlike the rest are left out.
    static func voice(of persona: Persona, model: String, dimension: Int, trimming: Bool = true) -> [Float]? {
        let all = persona.voiceSamples.map(\.embedding).filter { $0.model == model && $0.vector.count == dimension }
        let odd = trimming ? VoiceSampleReview.oddMask(VoiceSampleReview.fits(all)) : all.map { _ in false }
        let samples = all.indices.filter { !odd[$0] }.compactMap { unit(all[$0].vector) }
        guard !samples.isEmpty else { return nil }
        var sum = [Float](repeating: 0, count: dimension)
        for v in samples { for i in v.indices { sum[i] += v[i] } }
        return unit(sum)
    }

    static func unit(_ v: [Float]) -> [Float]? {
        guard !v.isEmpty, v.allSatisfy(\.isFinite) else { return nil }
        let norm = dot(v, v).squareRoot()
        guard norm > 0, norm.isFinite else { return nil }
        return v.map { $0 / norm }
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }
}

/// Adds voice samples to personas from lines the user tagged.
public enum VoiceEnrolment {
    /// The most samples a persona keeps; the oldest are dropped first.
    public static let maxSamples = 50

    /// Adds one sample to a persona.
    /// - Parameters:
    ///   - sample: The embedding of a line tagged with this persona.
    ///   - persona: The persona.
    /// - Returns: The persona with the sample added (a sample for the same
    ///   meeting and line replaces the old one).
    /// - Throws: ``VoiceMatchError/invalidEmbedding``,
    ///   ``VoiceMatchError/modelMismatch(expected:found:)``,
    ///   ``VoiceMatchError/dimensionMismatch(expected:found:)``.
    public static func enrol(_ sample: VoiceSample, into persona: Persona) throws -> Persona {
        guard VoiceMatcher.unit(sample.embedding.vector) != nil else { throw VoiceMatchError.invalidEmbedding }
        if let first = persona.voiceSamples.first?.embedding {
            guard first.model == sample.embedding.model else {
                throw VoiceMatchError.modelMismatch(expected: first.model, found: sample.embedding.model)
            }
            guard first.vector.count == sample.embedding.vector.count else {
                throw VoiceMatchError.dimensionMismatch(expected: first.vector.count, found: sample.embedding.vector.count)
            }
        }
        var p = persona
        p.voiceSamples.removeAll { $0.meetingID == sample.meetingID && $0.segmentIndex == sample.segmentIndex }
        p.voiceSamples.append(sample)
        if p.voiceSamples.count > maxSamples { p.voiceSamples.removeFirst(p.voiceSamples.count - maxSamples) }
        return p
    }
}
