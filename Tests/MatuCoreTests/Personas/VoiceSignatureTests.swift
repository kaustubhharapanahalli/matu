import Foundation
import Testing
@testable import MatuCore

/// The user's own voice signature: a recording of Me reading a passage,
/// embedded and kept as voice samples of Me. Fake embeddings only.
@Suite("Voice signature")
struct VoiceSignatureTests {
    static let model = VoiceFixtures.model
    static func turn(_ start: Double, _ end: Double, _ cluster: Int = 0, _ v: [Float] = [0, 1, 0]) -> SpeakerTurn {
        VoiceFixtures.turn(start, end, cluster, v)
    }

    /// Twenty seconds of one voice, as the model splits a read passage.
    static let reading = [Self.turn(0.4, 9.8), Self.turn(10.3, 19.6)]

    // MARK: Storage

    @Test func aSignatureSampleNamesNoMeeting() throws {
        #expect(throws: StoreError.invalidID(VoiceSignature.meetingID)) {
            try MeetingStore.validate(VoiceSignature.meetingID)
        }
        let s = VoiceSample(meetingID: VoiceSignature.meetingID, segmentIndex: 0, embedding: VoiceFixtures.e([1, 0, 0]))
        #expect(VoiceSignature.isSignature(s))
        #expect(!VoiceSignature.isSignature(VoiceSample(meetingID: "m-1", segmentIndex: 0, embedding: s.embedding)))
    }

    @Test func thePassageTakesAboutTwentySecondsToRead() {
        // About 150 words a minute when reading aloud: 40 to 70 words.
        let words = VoiceSignature.passage.split(whereSeparator: \.isWhitespace).count
        #expect((40...70).contains(words))
        #expect(VoiceSignature.minimumSeconds < VoiceSignature.suggestedSeconds)
    }

    // MARK: Embedding a recording

    @Test func theEmbeddingIsTheMeanOfTheSpeech() throws {
        let e = try VoiceSignature.embedding(of: [Self.turn(0, 10, 0, [1, 0, 0]), Self.turn(10, 20, 0, [0, 1, 0])],
                                             duration: 20, model: Self.model)
        #expect(e.model == Self.model)
        #expect(abs(e.vector[0] - e.vector[1]) < 1e-6)
        #expect(abs(VoiceMatcher.dot(e.vector, e.vector) - 1) < 1e-5)
    }

    @Test func aStrayVoiceIsLeftOutForTheOneThatSpokeMost() throws {
        // A cough or a passer-by the model files as a second voice.
        let e = try VoiceSignature.embedding(of: [Self.turn(0, 15, 0, [0, 1, 0]), Self.turn(15, 17, 1, [1, 0, 0])],
                                             duration: 20, model: Self.model)
        #expect(e.vector == [0, 1, 0])
    }

    @Test("Guard: a recording shorter than the minimum is rejected")
    func guardTooShortRecording() {
        #expect(throws: VoiceSignatureError.tooShort(seconds: 5, needed: VoiceSignature.minimumSeconds)) {
            try VoiceSignature.embedding(of: [Self.turn(0, 5)], duration: 5, model: Self.model)
        }
    }

    @Test("Guard: too little speech in a long recording is rejected")
    func guardTooLittleSpeech() {
        #expect(throws: VoiceSignatureError.tooShort(seconds: 3, needed: VoiceSignature.minimumSeconds)) {
            try VoiceSignature.embedding(of: [Self.turn(0, 3)], duration: 20, model: Self.model)
        }
        #expect(throws: VoiceSignatureError.tooShort(seconds: 0, needed: VoiceSignature.minimumSeconds)) {
            try VoiceSignature.embedding(of: [], duration: 20, model: Self.model)
        }
    }

    @Test("Guard: embeddings of another model are rejected")
    func guardModelMismatch() {
        let wrong = [VoiceFixtures.turn(0, 20, 0, [1, 0, 0], model: "other@2")]
        #expect(throws: VoiceMatchError.modelMismatch(expected: Self.model, found: "other@2")) {
            try VoiceSignature.embedding(of: wrong, duration: 20, model: Self.model)
        }
    }

    // MARK: Enrolling into Me

    @Test func aRecordingBecomesASampleOfMe() throws {
        let book = try VoiceSignature.add(VoiceFixtures.e([0, 1, 0]), to: try VoiceFixtures.book())
        #expect(book.me.voiceSamples.count == 1)
        #expect(book.me.voiceSamples.allSatisfy(VoiceSignature.isSignature))
        #expect(VoiceSignature.recordings(in: book) == 1)
        // Nobody else changed.
        #expect(book.persona("p-00000001") == (try VoiceFixtures.book()).persona("p-00000001"))
    }

    @Test func recordingAgainAddsASampleAndKeepsTheNewestFew() throws {
        var book = try VoiceFixtures.book()
        for i in 0..<(VoiceSignature.maxRecordings + 2) {
            book = try VoiceSignature.add(VoiceFixtures.e([Float(i + 1), 1, 0]), to: book)
        }
        let kept = book.me.voiceSamples.filter(VoiceSignature.isSignature)
        #expect(kept.count == VoiceSignature.maxRecordings)
        #expect(kept.map(\.segmentIndex) == Array(2..<(VoiceSignature.maxRecordings + 2)))
    }

    @Test func meetingSamplesOfMeAreKeptWhenRecording() throws {
        var book = try VoiceFixtures.book()
        var me = book.me
        me.voiceSamples = [VoiceSample(meetingID: "m-1", segmentIndex: 3, embedding: VoiceFixtures.e([0, 1, 0]))]
        book.replace(me)
        let out = try VoiceSignature.add(VoiceFixtures.e([0, 1, 0.1]), to: book)
        #expect(out.me.voiceSamples.map(\.meetingID) == ["m-1", VoiceSignature.meetingID])
    }

    @Test("Guard: a signature from another model than Me's samples is rejected")
    func guardEnrolModelMismatch() throws {
        let book = try VoiceSignature.add(VoiceFixtures.e([0, 1, 0]), to: try VoiceFixtures.book())
        #expect(throws: VoiceMatchError.modelMismatch(expected: Self.model, found: "other@2")) {
            try VoiceSignature.add(VoiceFixtures.e([0, 1, 0], model: "other@2"), to: book)
        }
    }

    @Test("Guard: forgetting removes only Me's samples")
    func guardForgetOnlyMe() throws {
        var book = try VoiceSignature.add(VoiceFixtures.e([0, 1, 0]), to: try VoiceFixtures.book())
        var me = book.me
        me.voiceSamples.append(VoiceSample(meetingID: "m-1", segmentIndex: 3, embedding: VoiceFixtures.e([0, 1, 0])))
        book.replace(me)
        let out = VoiceSignature.forget(in: book)
        #expect(out.me.voiceSamples.isEmpty)
        #expect(out.me.name == book.me.name)
        for id in ["p-00000001", "p-00000002"] {
            #expect(out.persona(id) == book.persona(id))
            #expect(out.persona(id)?.voiceSamples.isEmpty == false)
        }
    }

    // MARK: Matching

    /// Room voices: cluster 0 sounds like Priya, cluster 1 like the user.
    static let room = MeetingVoices(model: model, tracks: [TrackVoices(track: .room, turns: [
        Self.turn(0, 5, 0, [1, 0, 0]), Self.turn(5, 10, 1, [0, 0, 1]),
    ])], failures: [])

    static func bookWithSignature() throws -> PersonaBook {
        var b = try PersonaFixtures.book()
        var priya = try #require(b.persona("p-00000001"))
        priya.voiceSamples = [VoiceSample(meetingID: "old", segmentIndex: 0, embedding: VoiceFixtures.e([1, 0, 0]))]
        b.replace(priya)
        return try VoiceSignature.add(VoiceFixtures.e([0, 0, 1]), to: b)
    }

    @Test func meIsMatchedOnTheRoomTrackOnceMeHasASignature() throws {
        let present = [Persona.meID, "p-00000001", "p-00000002"]
        let with = RosterMatcher.match(voices: Self.room, track: .room, present: present, book: try Self.bookWithSignature())
        #expect(with[VoiceKey(track: .room, cluster: 1)] == Persona.meID)
        #expect(with[VoiceKey(track: .room, cluster: 0)] == "p-00000001")
        // Without it, two people are left for one voice and it stays unnamed.
        let without = VoiceSignature.forget(in: try Self.bookWithSignature())
        let none = RosterMatcher.match(voices: Self.room, track: .room, present: present, book: without)
        #expect(none[VoiceKey(track: .room, cluster: 1)] == nil)
    }

    @Test func aRoomVoiceThatSoundsLikeMeIsSuggested() throws {
        let transcript = [VoiceFixtures.seg(0, 5, .room), VoiceFixtures.seg(5, 10, .room)]
        let meeting = PipelineFixtures.meeting(mode: .inPerson, attendees: nil)
        let s = TagSuggester.suggestions(for: meeting, transcript: transcript, current: nil,
                                         book: try Self.bookWithSignature(), history: [], voices: Self.room).voices
        #expect(s.map(\.personaID) == ["p-00000001", Persona.meID])
        #expect(s.last?.lines == [1])
    }

    @Test("Guard: Me is never matched or suggested on a call's Others track")
    func guardNotOnOthers() throws {
        let others = MeetingVoices(model: Self.model, tracks: [TrackVoices(track: .others, turns: [
            Self.turn(0, 5, 0, [0, 0, 1]),
        ])], failures: [])
        let book = try Self.bookWithSignature()
        let matched = RosterMatcher.match(voices: others, track: .others,
                                          present: [Persona.meID, "p-00000001", "p-00000002"], book: book)
        #expect(!matched.values.contains(Persona.meID))
        let transcript = [VoiceFixtures.seg(0, 5, .others)]
        let s = TagSuggester.suggestions(for: PipelineFixtures.meeting(attendees: nil), transcript: transcript,
                                         current: nil, book: book, history: [], voices: others).voices
        #expect(!s.contains { $0.personaID == Persona.meID })
    }

    @Test("Determinism: the same recording gives the same embedding and book")
    func determinism() throws {
        let turns = [Self.turn(0, 9, 0, [0.2, 0.9, 0.1]), Self.turn(9, 12, 1, [1, 0, 0]),
                     Self.turn(12, 20, 0, [0.1, 1, 0])]
        let a = try VoiceSignature.embedding(of: turns, duration: 20, model: Self.model)
        let b = try VoiceSignature.embedding(of: turns.reversed(), duration: 20, model: Self.model)
        #expect(a == b)
        let base = try VoiceFixtures.book()
        #expect(try VoiceSignature.add(a, to: base) == VoiceSignature.add(b, to: base))
        let data1 = try PersonaStore.encode(try VoiceSignature.add(a, to: base))
        let data2 = try PersonaStore.encode(try VoiceSignature.add(a, to: base))
        #expect(data1 == data2)
    }
}

/// Functional: a recording goes through the voice model into personas.json,
/// and an in-person meeting then names the user's voice.
@Suite("Voice signature: pipeline")
struct VoiceSignaturePipelineTests {
    @Test("Functional: a recorded signature names the user's voice in an in-person meeting")
    func signatureNamesMeInTheRoom() async throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let personas = PersonaStore(root: store.root)
        var start = try PersonaFixtures.book()
        var priya = try #require(start.persona("p-00000001"))
        priya.voiceSamples = [VoiceSample(meetingID: "old", segmentIndex: 0, embedding: VoiceFixtures.e([1, 0, 0]))]
        start.replace(priya)
        try personas.save(start)

        // The user reads the passage: the model hears one voice like the fixture's second.
        let reading = FakeVoiceProfiler(["signature.caf": .turns(VoiceSignatureTests.reading)])
        let file = root.url.appendingPathComponent("signature.caf")
        let saved = try await VoiceSignature.enrol(recording: file, duration: 20, profiler: reading, store: personas)
        #expect(reading.calls == [.init(fileName: "signature.caf", voices: .exactly(1))])
        #expect(saved.me.voiceSamples.count == 1)
        #expect(try personas.load() == saved)

        // An in-person meeting with Priya and the user.
        let room = FakeVoiceProfiler(["mic.caf": .turns(FakeVoiceProfiler.twoVoices)])
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let pipeline = MeetingPipeline(store: store,
                                       transcriber: PipelineFakeTranscriber([.room: .segments(try PipelineFixtures.system())]),
                                       chat: chat, clock: FixedClock(PipelineFixtures.createdAt),
                                       timeZone: PipelineFixtures.utc, voiceProfiler: room)
        var m = PipelineFixtures.meeting(mode: .inPerson, attendees: nil)
        m.present = [Persona.meID, "p-00000001", "p-00000002"]
        let meeting = try PipelineFixtures.create(m, in: store)
        let done = try await pipeline.process(id: meeting.id, settings: PipelineFixtures.settings)
        #expect(done.status == .ready)
        let md = try PipelineFixtures.text(.transcriptMarkdown, meeting.id, store)
        #expect(md.contains("**[00:00] Priya Raman:** Hi, thanks for making time."))
        #expect(md.contains("**[01:41] Me:** Does it beat the baseline"))
    }

    @Test("Guard: a short recording changes nothing on disk")
    func guardShortRecordingWritesNothing() async throws {
        let root = try TempRoot()
        let personas = PersonaStore(root: root.url)
        try personas.save(try PersonaFixtures.book())
        let before = try personas.load()
        let profiler = FakeVoiceProfiler(["signature.caf": .turns([VoiceSignatureTests.turn(0, 4)])])
        await #expect(throws: VoiceSignatureError.tooShort(seconds: 4, needed: VoiceSignature.minimumSeconds)) {
            try await VoiceSignature.enrol(recording: root.url.appendingPathComponent("signature.caf"),
                                           duration: 4, profiler: profiler, store: personas)
        }
        #expect(profiler.calls.isEmpty)   // rejected before the model runs
        #expect(try personas.load() == before)
    }
}
