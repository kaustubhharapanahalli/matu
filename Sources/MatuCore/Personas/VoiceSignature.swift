import Foundation

/// Why a voice signature could not be made from a recording.
public enum VoiceSignatureError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The recording, or the speech the voice model found in it, was shorter
    /// than ``VoiceSignature/minimumSeconds``.
    case tooShort(seconds: Double, needed: Double)

    /// A sentence for the user saying what went wrong.
    public var description: String {
        switch self {
        case .tooShort(let s, let n):
            return "Matu heard \(Int(s.rounded())) seconds of your voice and needs at least \(Int(n.rounded())). "
                + "Record again and read the whole passage."
        }
    }
}

/// The user's own voice signature: a recording of the user reading a short
/// passage, kept as voice samples of Me.
///
/// Why it exists: on a call the microphone track is the user, so Matu never
/// needs the user's voice there. An in-person recording has one microphone
/// for the whole room, and Matu can only tell which room voice is the user's
/// if Me has voice samples. Before this, Me only got samples when the user
/// tagged their own lines in a room recording by hand.
///
/// Storage: a signature sample is an ordinary ``VoiceSample`` of Me whose
/// ``VoiceSample/meetingID`` is ``meetingID``. That id is hidden (it starts
/// with a dot), so ``MeetingStore`` refuses it as a meeting id and it can
/// never name or collide with a real meeting. Re-saving a meeting's tags
/// replaces only that meeting's samples, so signature samples survive it,
/// and `personas.json` keeps its format. The audio itself is not part of the
/// sample: the app keeps the newest recording in Application Support on this
/// Mac for "Play a sample", and nothing leaves the Mac.
public enum VoiceSignature {
    /// The meeting id of every signature sample. Not a valid meeting id.
    public static let meetingID = ".voice-signature"
    /// The least speech accepted, in seconds. Below this the embedding is
    /// too noisy to recognise anyone by (unverified: chosen, not measured).
    public static let minimumSeconds: Double = 8
    /// How long reading ``passage`` takes, in seconds, at a steady pace.
    public static let suggestedSeconds: Double = 20
    /// The most recordings kept on Me; the oldest go first.
    public static let maxRecordings = 5

    /// Plain text to read aloud. It names no one, and has a mix of short and
    /// long words and some numbers, so the voice is heard on varied sounds.
    public static let passage = """
        Matu keeps my meeting notes on this Mac. When I talk with people in the same room, \
        it listens for my voice so it can tell my words from theirs. I am reading this at an \
        easy pace, the way I would speak across a table. Seven, eight, nine, ten. \
        The quick brown fox jumps over the lazy dog, and then we get back to work.
        """

    /// `true` for a sample that came from a signature recording.
    public static func isSignature(_ sample: VoiceSample) -> Bool { sample.meetingID == meetingID }

    /// How many signature recordings Me holds.
    public static func recordings(in book: PersonaBook) -> Int {
        book.me.voiceSamples.filter(isSignature).count
    }

    /// The embedding of a recording, from the turns the voice model found.
    ///
    /// The voice that spoke longest is taken (a lower cluster wins a tie), so
    /// a cough or a passer-by the model files as a second voice is left out.
    /// The result is the normalised mean of that voice's turns, in time
    /// order, so the same turns in any order give the same embedding.
    /// - Parameters:
    ///   - turns: The model's turns for the recording.
    ///   - duration: The recording's length in seconds.
    ///   - model: The id of the model that made the turns.
    /// - Throws: ``VoiceSignatureError/tooShort(seconds:needed:)`` when the
    ///   recording or that voice's speech is under ``minimumSeconds``;
    ///   ``VoiceMatchError/modelMismatch(expected:found:)`` for a turn of
    ///   another model; ``VoiceMatchError`` for an invalid embedding.
    public static func embedding(of turns: [SpeakerTurn], duration: Double, model: String) throws -> VoiceEmbedding {
        try checkLength(duration)
        if let stray = turns.first(where: { $0.embedding.model != model }) {
            throw VoiceMatchError.modelMismatch(expected: model, found: stray.embedding.model)
        }
        var speech: [Int: Double] = [:]
        for t in turns { speech[t.cluster, default: 0] += max(0, t.end - t.start) }
        let voice = speech.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first
        let seconds = voice?.value ?? 0
        guard let voice, seconds >= minimumSeconds else {
            throw VoiceSignatureError.tooShort(seconds: seconds, needed: minimumSeconds)
        }
        let ordered = turns.filter { $0.cluster == voice.key }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        return try VoiceClusters.mean(ordered.map(\.embedding))
    }

    /// Adds a signature to Me through ``VoiceEnrolment/enrol(_:into:)``, so it
    /// is checked against Me's other samples like any tagged line.
    /// - Parameters:
    ///   - embedding: The recording's embedding.
    ///   - book: The persona book.
    /// - Returns: The book with the new sample on Me; at most
    ///   ``maxRecordings`` signature samples are kept, the oldest dropped.
    ///   Me's samples from meetings and every other persona are untouched.
    /// - Throws: ``VoiceMatchError`` when the embedding is invalid or of
    ///   another model or length than Me's samples.
    public static func add(_ embedding: VoiceEmbedding, to book: PersonaBook) throws -> PersonaBook {
        let me = book.me
        let next = (me.voiceSamples.filter(isSignature).map(\.segmentIndex).max() ?? -1) + 1
        var updated = try VoiceEnrolment.enrol(VoiceSample(meetingID: meetingID, segmentIndex: next, embedding: embedding),
                                               into: me)
        let signatures = updated.voiceSamples.filter(isSignature).map(\.segmentIndex).sorted()
        if signatures.count > maxRecordings {
            let dropped = Set(signatures.prefix(signatures.count - maxRecordings))
            updated.voiceSamples.removeAll { isSignature($0) && dropped.contains($0.segmentIndex) }
        }
        var out = book
        out.replace(updated)
        return out
    }

    /// Forgets the user's voice: every voice sample of Me, from recordings
    /// and from tagged meeting lines. Nobody else's samples change.
    ///
    /// A meeting whose tags are saved again with a line tagged as Me gives
    /// Me a sample again; that is the user tagging, not Matu remembering.
    public static func forget(in book: PersonaBook) -> PersonaBook {
        var me = book.me
        guard !me.voiceSamples.isEmpty else { return book }
        me.voiceSamples = []
        var out = book
        out.replace(me)
        return out
    }

    /// Embeds a recording and saves it into `personas.json` as a sample of Me.
    ///
    /// The length is checked before the model runs, and nothing is written
    /// unless every step succeeds.
    /// - Parameters:
    ///   - recording: The audio file (the microphone track of the recording).
    ///   - duration: Its length in seconds.
    ///   - profiler: The same voice model the meeting pipeline uses; it is
    ///     told the file holds exactly one voice.
    ///   - store: Where `personas.json` lives.
    /// - Returns: The saved book.
    /// - Throws: ``VoiceSignatureError``, ``VoiceMatchError``, the profiler's
    ///   errors, or the store's.
    @discardableResult
    public static func enrol(recording: URL, duration: Double, profiler: any VoiceProfiling,
                             store: PersonaStore) async throws -> PersonaBook {
        try checkLength(duration)
        let turns = try await profiler.turns(in: recording, voices: .exactly(1))
        let e = try embedding(of: turns, duration: duration, model: profiler.modelID)
        let book = try add(e, to: try store.load())
        try store.save(book)
        return book
    }

    private static func checkLength(_ duration: Double) throws {
        guard duration.isFinite, duration >= minimumSeconds else {
            throw VoiceSignatureError.tooShort(seconds: duration.isFinite ? max(0, duration) : 0, needed: minimumSeconds)
        }
    }
}
