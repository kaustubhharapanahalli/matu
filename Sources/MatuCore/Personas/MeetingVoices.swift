import Foundation

// Voices within one meeting: the turns a voice profiler found,
// how they map onto transcript lines, the suggestions they give, and the
// samples they enrol when the user saves tags. Pure logic; the model lives
// behind ``VoiceProfiling``.

/// The turns found on one track.
public struct TrackVoices: Codable, Hashable, Sendable {
    /// The track the turns were found on.
    public var track: Speaker
    /// In time order (start, then end, then cluster).
    public var turns: [SpeakerTurn]

    /// Creates the turns of a track, sorted into time order.
    public init(track: Speaker, turns: [SpeakerTurn]) {
        self.track = track
        self.turns = turns.sorted(by: TrackVoices.precedes)
    }

    static func precedes(_ a: SpeakerTurn, _ b: SpeakerTurn) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end < b.end }
        return a.cluster < b.cluster
    }
}

/// A track the voice profiler could not split, with the reason shown to the user.
public struct VoiceFailure: Codable, Hashable, Sendable {
    /// The track that could not be split.
    public var track: Speaker
    /// Why, in words for the user.
    public var message: String

    /// Creates a failure.
    public init(track: Speaker, message: String) {
        self.track = track
        self.message = message
    }
}

/// One meeting's `voices.json`: the voice turns of its diarised tracks and
/// the tracks that failed. Written by the pipeline; never edited by hand.
public struct MeetingVoices: Hashable, Sendable {
    /// The `voices.json` format this code writes and the newest it reads.
    public static let schemaVersion = 1

    /// The embedding model id every turn's embedding carries.
    public var model: String
    /// At most one entry per track, in track order.
    public var tracks: [TrackVoices]
    /// Tracks that could not be split, in track order.
    public var failures: [VoiceFailure]

    /// Creates the content of a `voices.json`, with tracks and failures sorted
    /// into track order.
    public init(model: String, tracks: [TrackVoices], failures: [VoiceFailure]) {
        self.model = model
        func order(_ s: Speaker) -> Int { Speaker.allCases.firstIndex(of: s) ?? 0 }
        self.tracks = tracks.sorted { order($0.track) < order($1.track) }
        self.failures = failures.sorted {
            order($0.track) != order($1.track) ? order($0.track) < order($1.track) : $0.message < $1.message
        }
    }

    /// The turns of `track`; empty when it was not diarised.
    public func turns(on track: Speaker) -> [SpeakerTurn] {
        tracks.first { $0.track == track }?.turns ?? []
    }

    /// The mean embedding of every turn of one voice.
    /// - Throws: ``VoiceMatchError/invalidEmbedding`` when the voice has no
    ///   turns; otherwise as ``VoiceClusters/mean(_:)``.
    public func meanEmbedding(of key: VoiceKey) throws -> VoiceEmbedding {
        try VoiceClusters.mean(turns(on: key.track).filter { $0.cluster == key.cluster }.map(\.embedding))
    }

    /// Why a `voices.json` (or a profiler's answer) cannot be used.
    public struct Invalid: Error, Hashable, CustomStringConvertible {
        /// What is wrong.
        public var description: String
    }

    /// Checks what the file format promises: one entry per track, turns that
    /// start before they end at finite times from 00:00, clusters from 0, and
    /// embeddings of one model and one non-zero length.
    /// - Throws: ``Invalid``.
    public static func validate(_ v: MeetingVoices) throws {
        let tracks = v.tracks.map(\.track)
        guard Set(tracks).count == tracks.count else { throw Invalid(description: "a track is listed twice") }
        var dimension: Int?
        for t in v.tracks {
            for turn in t.turns {
                guard turn.start.isFinite, turn.end.isFinite, turn.start >= 0, turn.start < turn.end else {
                    throw Invalid(description: "a \(t.track.label) turn has invalid times \(turn.start)–\(turn.end)")
                }
                guard turn.cluster >= 0 else {
                    throw Invalid(description: "a \(t.track.label) turn has cluster \(turn.cluster)")
                }
                guard turn.embedding.model == v.model else {
                    throw Invalid(description: "a turn's embedding was made by \(turn.embedding.model), not \(v.model)")
                }
                let n = turn.embedding.vector.count
                guard n > 0, turn.embedding.vector.allSatisfy(\.isFinite) else {
                    throw Invalid(description: "a \(t.track.label) turn has an empty or non-finite embedding")
                }
                if let d = dimension, d != n {
                    throw Invalid(description: "embeddings have \(d) and \(n) numbers")
                }
                dimension = n
            }
        }
    }

    private struct File: Codable {
        var schemaVersion: Int
        var model: String
        var tracks: [TrackVoices]
        var failures: [VoiceFailure]

        init(schemaVersion: Int, model: String, tracks: [TrackVoices], failures: [VoiceFailure]) {
            self.schemaVersion = schemaVersion
            self.model = model
            self.tracks = tracks
            self.failures = failures
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            model = try c.decode(String.self, forKey: .model)
            tracks = try c.decodeIfPresent([TrackVoices].self, forKey: .tracks) ?? []
            failures = try c.decodeIfPresent([VoiceFailure].self, forKey: .failures) ?? []
        }
    }

    private struct Header: Decodable { var schemaVersion: Int? }

    /// The bytes of `voices.json`. The same voices give the same bytes.
    static func encode(_ v: MeetingVoices) throws -> Data {
        try StoreCoding.encoder().encode(File(schemaVersion: schemaVersion, model: v.model,
                                              tracks: v.tracks, failures: v.failures))
    }

    /// Reads `voices.json`: version first, then strict about types and ``validate(_:)``.
    /// - Throws: ``PersonaError/unsupportedSchemaVersion(file:found:supported:)`` or ``Invalid``.
    static func decode(_ data: Data) throws -> MeetingVoices {
        let decoder = StoreCoding.decoder()
        let version: Int
        do { version = (try decoder.decode(Header.self, from: data).schemaVersion) ?? 1 } catch {
            throw Invalid(description: MeetingStore.describe(error))
        }
        guard version <= schemaVersion else {
            throw PersonaError.unsupportedSchemaVersion(file: MeetingFile.voicesJSON.fileName,
                                                        found: version, supported: schemaVersion)
        }
        guard version >= 1 else { throw Invalid(description: "schemaVersion \(version) is below 1") }
        let file: File
        do { file = try decoder.decode(File.self, from: data) } catch {
            throw Invalid(description: MeetingStore.describe(error))
        }
        let v = MeetingVoices(model: file.model, tracks: file.tracks, failures: file.failures)
        try validate(v)
        return v
    }
}

/// One voice of one meeting: a cluster on a track.
public struct VoiceKey: Hashable, Sendable {
    /// The track the voice is on.
    public var track: Speaker
    /// The voice's cluster within that track (`SpeakerTurn.cluster`).
    public var cluster: Int

    /// Creates a key.
    public init(track: Speaker, cluster: Int) {
        self.track = track
        self.cluster = cluster
    }
}

/// Which voice spoke each transcript line, by time overlap.
///
/// A line takes the voice of its own track whose turns overlap it longest
/// (overlaps of one voice are summed). Touching is not overlapping. An equal
/// split goes to the lower cluster. A zero-length line takes the voice of the
/// turn it starts in. A line with no overlapping turn, or on a track that was
/// not diarised, has no voice. Voices are labelled "Voice 1", "Voice 2"… in
/// order of their first line.
public struct LineVoices: Hashable, Sendable {
    /// The voice label of each line that has a voice, by line index.
    public let names: [Int: String]
    /// Every voice that has a line, in label order.
    public let keys: [VoiceKey]
    private let byLine: [Int: VoiceKey]
    private let labels: [VoiceKey: String]

    /// - Parameters:
    ///   - transcript: The meeting's segments.
    ///   - voices: Its `voices.json`; `nil` gives no voices.
    public init(transcript: [TranscriptSegment], voices: MeetingVoices?) {
        var byLine: [Int: VoiceKey] = [:]
        var keys: [VoiceKey] = []
        var labels: [VoiceKey: String] = [:]
        var names: [Int: String] = [:]
        for (i, seg) in transcript.enumerated() {
            guard let turns = voices?.turns(on: seg.speaker), !turns.isEmpty,
                  let cluster = Self.cluster(of: seg, in: turns) else { continue }
            let key = VoiceKey(track: seg.speaker, cluster: cluster)
            byLine[i] = key
            if labels[key] == nil {
                keys.append(key)
                labels[key] = "Voice \(keys.count)"
            }
            names[i] = labels[key]
        }
        self.byLine = byLine
        self.keys = keys
        self.labels = labels
        self.names = names
    }

    /// The voice of line `index`, or `nil`.
    public func voice(ofLine index: Int) -> VoiceKey? { byLine[index] }

    /// The lines of one voice, in order.
    public func lines(of key: VoiceKey) -> [Int] { byLine.filter { $0.value == key }.map(\.key).sorted() }

    /// "Voice N" for a voice with lines; `nil` otherwise.
    public func label(of key: VoiceKey) -> String? { labels[key] }

    /// The cluster a line belongs to, per the rules above.
    static func cluster(of seg: TranscriptSegment, in turns: [SpeakerTurn]) -> Int? {
        if seg.end <= seg.start {
            return turns.filter { $0.start <= seg.start && seg.start < $0.end }.map(\.cluster).min()
        }
        var total: [Int: Double] = [:]
        for t in turns {
            let o = overlap(seg, t)
            if o > 0 { total[t.cluster, default: 0] += o }
        }
        return total.sorted {
            abs($0.value - $1.value) > tieTolerance ? $0.value > $1.value : $0.key < $1.key
        }.first?.key
    }

    private static let tieTolerance = 1e-9

    /// Index in `turns` of the turn that overlaps `seg` longest (or that a
    /// zero-length `seg` starts in); ties go to the earlier turn.
    static func bestTurn(of seg: TranscriptSegment, in turns: [SpeakerTurn], cluster: Int? = nil) -> Int? {
        let candidates = turns.indices.filter { cluster == nil || turns[$0].cluster == cluster }
        if seg.end <= seg.start {
            return candidates.first { turns[$0].start <= seg.start && seg.start < turns[$0].end }
        }
        var best: (index: Int, overlap: Double)?
        for i in candidates {
            let o = overlap(seg, turns[i])
            if o > 0, o > (best?.overlap ?? 0) + tieTolerance { best = (i, o) }
        }
        return best?.index
    }

    private static func overlap(_ seg: TranscriptSegment, _ t: SpeakerTurn) -> Double {
        max(0, min(seg.end, t.end) - max(seg.start, t.start))
    }
}

/// Averages voice embeddings.
public enum VoiceClusters {
    /// The normalised mean of unit-normalised embeddings, so a long turn does
    /// not outweigh a short one by loudness.
    /// - Parameter embeddings: At least one, all of one model and length.
    /// - Throws: ``VoiceMatchError/invalidEmbedding`` for no embeddings, a
    ///   zero, empty or non-finite one, or a mean of zero;
    ///   ``VoiceMatchError/modelMismatch(expected:found:)`` and
    ///   ``VoiceMatchError/dimensionMismatch(expected:found:)`` for a mix.
    public static func mean(_ embeddings: [VoiceEmbedding]) throws -> VoiceEmbedding {
        guard let first = embeddings.first else { throw VoiceMatchError.invalidEmbedding }
        var sum = [Float](repeating: 0, count: first.vector.count)
        for e in embeddings {
            guard e.model == first.model else {
                throw VoiceMatchError.modelMismatch(expected: first.model, found: e.model)
            }
            guard e.vector.count == first.vector.count else {
                throw VoiceMatchError.dimensionMismatch(expected: first.vector.count, found: e.vector.count)
            }
            guard let u = VoiceMatcher.unit(e.vector) else { throw VoiceMatchError.invalidEmbedding }
            for i in u.indices { sum[i] += u[i] }
        }
        guard let mean = VoiceMatcher.unit(sum) else { throw VoiceMatchError.invalidEmbedding }
        return VoiceEmbedding(model: first.model, vector: mean)
    }

    /// Turns shorter than this are left out of a sample when a longer one
    /// is there (unverified: chosen, not measured; FluidAudio's own pipeline
    /// skips segments under one second when it builds speaker embeddings).
    public static let minSampleTurnSeconds = 1.0

    /// The mean of the turns a voice sample is made from, leaving out turns
    /// too short to say much about a voice and turns that sound unlike the
    /// rest. Why: a one-word turn, or a turn of a second person the voice
    /// model put in the same voice, made the whole sample less like the
    /// person.
    ///
    /// Short turns go only when one at least ``minSampleTurnSeconds`` long
    /// is there; odd turns go by the rule of ``VoiceSampleReview``, which
    /// needs three turns or more. Neither step leaves nothing.
    /// - Parameter turns: The turns, in any order.
    /// - Throws: As ``mean(_:)``.
    public static func sampleMean(_ turns: [SpeakerTurn]) throws -> VoiceEmbedding {
        let long = turns.filter { $0.end - $0.start >= minSampleTurnSeconds }
        let kept = long.isEmpty ? turns : long
        let embeddings = kept.map(\.embedding)
        let odd = VoiceSampleReview.oddMask(VoiceSampleReview.fits(embeddings))
        return try mean(embeddings.indices.filter { !odd[$0] }.map { embeddings[$0] })
    }
}

/// A persona proposed for the untagged lines of one voice. Never applied by itself.
public struct VoiceSuggestion: Hashable, Sendable {
    /// The voice the suggestion is for.
    public var voice: VoiceKey
    /// "Voice N", as the lines show it.
    public var label: String
    /// The proposed persona's id.
    public var personaID: String
    /// The persona's current name.
    public var name: String
    /// Cosine similarity of the voice's mean embedding to the persona's voice.
    public var similarity: Float
    /// The voice's lines that have no line tag, in order.
    public var lines: [Int]

    /// Creates a suggestion.
    public init(voice: VoiceKey, label: String, personaID: String, name: String, similarity: Float, lines: [Int]) {
        self.voice = voice
        self.label = label
        self.personaID = personaID
        self.name = name
        self.similarity = similarity
        self.lines = lines
    }
}

extension TagSuggester {
    /// One suggestion per voice that sounds like a persona (``VoiceMatcher``
    /// with its default threshold and margin), for that voice's untagged
    /// lines. A voice whose track is already tagged with the same persona,
    /// or with no untagged lines, gets none. Me is never suggested on a
    /// call's Others track, and once the user has said who was there, nobody
    /// else is (``candidates(on:present:_:)``).
    static func voiceSuggestions(transcript: [TranscriptSegment], current: SpeakerAssignments?,
                                 book: PersonaBook, voices: MeetingVoices?,
                                 present: [String]? = nil) -> [VoiceSuggestion] {
        guard let voices, let matcher = try? VoiceMatcher() else { return [] }
        let lineVoices = LineVoices(transcript: transcript, voices: voices)
        let tagged = Set((current?.lines ?? []).filter { SpeakerAssignments.matches($0, transcript) }.map(\.index))
        var out: [VoiceSuggestion] = []
        for key in lineVoices.keys {
            let lines = lineVoices.lines(of: key).filter { !tagged.contains($0) }
            guard !lines.isEmpty, let label = lineVoices.label(of: key),
                  let mean = try? voices.meanEmbedding(of: key),
                  let match = try? matcher.match(mean, among: candidates(on: key.track, present: present, book)),
                  let persona = book.persona(match.personaID),
                  current?.tracks[key.track] != match.personaID else { continue }
            out.append(VoiceSuggestion(voice: key, label: label, personaID: persona.id, name: persona.name,
                                       similarity: match.similarity, lines: lines))
        }
        return out
    }

    /// The personas a voice on `track` may be suggested as. On a call's
    /// Others track the user is never one: their voice is the Me track, so a
    /// voice there that sounds like their signature is someone else.
    ///
    /// With ``Meeting/present`` answered (not empty), only those people are
    /// candidates. Why: a voice can only be someone who was there, and
    /// leaving out everyone else removes most of the people it could be
    /// mistaken for.
    static func candidates(on track: Speaker, present: [String]? = nil, _ book: PersonaBook) -> [Persona] {
        let here = present.flatMap { $0.isEmpty ? nil : Set($0) }
        return book.personas.filter { p in
            !(track == .others && p.isMe) && (here?.contains(p.id) ?? true)
        }
    }
}

/// Why a voice could not be enrolled when tags were saved. The tags are saved regardless.
public enum VoiceEnrolmentProblem: Hashable, Sendable, CustomStringConvertible {
    /// The persona's existing samples are of another model or length.
    case rejected(personaID: String, name: String, reason: VoiceMatchError)
    /// `voices.json` could not be read.
    case unreadableVoices(String)

    /// A sentence for the user saying what was not saved and why.
    public var description: String {
        switch self {
        case .rejected(_, let name, let reason): return "\(name)'s voice was not saved: \(reason.description)"
        case .unreadableVoices(let why): return "Voices could not be saved: \(why)"
        }
    }
}

extension VoiceEnrolment {
    /// The persona book with this meeting's voice samples rebuilt from its tags.
    ///
    /// Every sample from `meetingID` is removed first, so saving again (or
    /// untagging) never leaves an old sample behind. Then each persona gets
    /// one sample per voice it was tagged on: the mean embedding of the turns
    /// under its lines. A line counts when it has a line tag, or when its
    /// track is tagged and that track holds a single voice (with several, the
    /// track tag does not say whose voice is whose).
    ///
    /// - Parameters:
    ///   - meetingID: The meeting.
    ///   - transcript: Its segments.
    ///   - assignments: The tags being saved.
    ///   - voices: Its `voices.json`; `nil` returns `book` unchanged.
    ///   - book: The persona book.
    /// - Returns: The new book, and the personas that could not take a sample
    ///   (they keep their other samples).
    public static func enrolMeeting(_ meetingID: String, transcript: [TranscriptSegment],
                                    assignments: SpeakerAssignments, voices: MeetingVoices?,
                                    book: PersonaBook) -> (book: PersonaBook, problems: [VoiceEnrolmentProblem]) {
        guard let voices else { return (book, []) }
        var out = book
        for p in book.personas where p.voiceSamples.contains(where: { $0.meetingID == meetingID }) {
            var q = p
            q.voiceSamples.removeAll { $0.meetingID == meetingID }
            out.replace(q)
        }
        let lineVoices = LineVoices(transcript: transcript, voices: voices)
        let lineTags = Dictionary(assignments.lines.filter { SpeakerAssignments.matches($0, transcript) }
            .map { ($0.index, $0.personaID) }, uniquingKeysWith: { a, _ in a })

        struct Group { var personaID: String; var key: VoiceKey; var firstLine: Int; var turns: Set<Int> }
        var groups: [Group] = []
        for (i, seg) in transcript.enumerated() {
            guard let key = lineVoices.voice(ofLine: i) else { continue }
            let turns = voices.turns(on: key.track)
            let singleVoice = Set(turns.map(\.cluster)).count == 1
            guard let personaID = lineTags[i] ?? (singleVoice ? assignments.tracks[key.track] : nil),
                  out.persona(personaID) != nil,
                  let turn = LineVoices.bestTurn(of: seg, in: turns, cluster: key.cluster) else { continue }
            if let g = groups.firstIndex(where: { $0.personaID == personaID && $0.key == key }) {
                groups[g].turns.insert(turn)
            } else {
                groups.append(Group(personaID: personaID, key: key, firstLine: i, turns: [turn]))
            }
        }

        var problems: [VoiceEnrolmentProblem] = []
        var personaOrder: [String] = []
        for g in groups where !personaOrder.contains(g.personaID) { personaOrder.append(g.personaID) }
        for id in personaOrder {
            guard let start = out.persona(id) else { continue }
            var p = start
            do {
                for g in groups where g.personaID == id {
                    let turns = voices.turns(on: g.key.track)
                    let mean = try VoiceClusters.sampleMean(g.turns.sorted().map { turns[$0] })
                    p = try enrol(VoiceSample(meetingID: meetingID, segmentIndex: g.firstLine, embedding: mean), into: p)
                }
                out.replace(p)
            } catch let e as VoiceMatchError {
                problems.append(.rejected(personaID: id, name: start.name, reason: e))
            } catch {
                problems.append(.rejected(personaID: id, name: start.name, reason: .invalidEmbedding))
            }
        }
        return (out, problems)
    }
}

extension MeetingStore {
    /// Writes the meeting's `voices.json` atomically.
    /// - Throws: `StoreError.notFound`, `StoreError.invalidID`, `StoreError.writeFailed`.
    public func saveVoices(_ voices: MeetingVoices, id: String) throws {
        let folder = try existingFolder(id)
        let data: Data
        do { data = try MeetingVoices.encode(voices) } catch {
            throw StoreError.writeFailed(id: id, file: .voicesJSON, reason: Self.describe(error))
        }
        do {
            try data.write(to: folder.appendingPathComponent(MeetingFile.voicesJSON.fileName), options: .atomic)
        } catch {
            throw StoreError.writeFailed(id: id, file: .voicesJSON, reason: error.localizedDescription)
        }
    }

    /// Reads the meeting's `voices.json`.
    /// - Returns: The voices, or `nil` when the meeting was never diarised.
    /// - Throws: `StoreError.notFound`, `StoreError.corrupt`,
    ///   ``PersonaError/unsupportedSchemaVersion(file:found:supported:)``.
    public func loadVoices(id: String) throws -> MeetingVoices? {
        let url = try existingFolder(id).appendingPathComponent(MeetingFile.voicesJSON.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try MeetingVoices.decode(try Data(contentsOf: url))
        } catch let e as PersonaError {
            throw e
        } catch {
            throw StoreError.corrupt(id: id, file: .voicesJSON, reason: Self.describe(error))
        }
    }
}
