import Foundation
import Testing
@testable import MatuCore

/// Fake embeddings and hand-made turns. The real model is tested in
/// MatuPlatformTests (`FluidVoiceProfilerTests`).
enum VoiceFixtures {
    static let model = "fake-voice@1"
    static func e(_ v: [Float], model: String = model) -> VoiceEmbedding { VoiceEmbedding(model: model, vector: v) }
    static func turn(_ start: Double, _ end: Double, _ cluster: Int, _ v: [Float] = [1, 0, 0],
                     model: String = model) -> SpeakerTurn {
        SpeakerTurn(start: start, end: end, cluster: cluster, embedding: e(v, model: model))
    }
    static func seg(_ start: Double, _ end: Double, _ speaker: Speaker = .others,
                    _ text: String = "words") -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, speaker: speaker, text: text)
    }
    static func voices(_ turns: [SpeakerTurn], track: Speaker = .others,
                       failures: [VoiceFailure] = []) -> MeetingVoices {
        MeetingVoices(model: model, tracks: [TrackVoices(track: track, turns: turns)], failures: failures)
    }

    /// Cluster 0 sounds like Priya ([1, 0, 0]), cluster 1 like nobody ([0, 0, 1]).
    static let turns: [SpeakerTurn] = [
        turn(0, 5, 0, [1, 0.05, 0]),
        turn(5, 8, 1, [0, 0, 1]),
        turn(8, 12, 0, [1, 0, 0.05]),
        turn(20, 25, 1, [0, 0.05, 1]),
    ]

    /// Lines chosen to hit each mapping rule; see `TurnToLineTests`.
    static let transcript: [TranscriptSegment] = [
        seg(0, 5),        // 0: exactly turn 0                     → cluster 0
        seg(4, 7),        // 1: 1 s of cluster 0, 2 s of cluster 1 → cluster 1
        seg(5, 12),       // 2: 3 s of cluster 1, 4 s of cluster 0 → cluster 0 (two turns summed)
        seg(13, 19),      // 3: in the gap                         → none
        seg(0, 5, .me),   // 4: the Me track is not diarised       → none
        seg(25, 30),      // 5: only touches the end of turn 3     → none
        seg(21, 21),      // 6: zero length, inside turn 3         → cluster 1
        seg(3, 7),        // 7: 2 s of each                        → tie, lower cluster 0
    ]

    static func book() throws -> PersonaBook {
        var b = try PersonaFixtures.book()
        var priya = try #require(b.persona("p-00000001"))
        priya.voiceSamples = [VoiceSample(meetingID: "old", segmentIndex: 0, embedding: e([1, 0, 0]))]
        var sam = try #require(b.persona("p-00000002"))
        sam.voiceSamples = [VoiceSample(meetingID: "old", segmentIndex: 1, embedding: e([0, 1, 0]))]
        b.replace(priya)
        b.replace(sam)
        return b
    }
}

@Suite("Voices: turns onto lines")
struct TurnToLineTests {
    let lines = LineVoices(transcript: VoiceFixtures.transcript, voices: VoiceFixtures.voices(VoiceFixtures.turns))

    @Test func eachLineTakesTheVoiceWithMostOverlap() {
        #expect(lines.voice(ofLine: 0) == VoiceKey(track: .others, cluster: 0))
        #expect(lines.voice(ofLine: 1) == VoiceKey(track: .others, cluster: 1))
        #expect(lines.voice(ofLine: 2) == VoiceKey(track: .others, cluster: 0))
    }

    @Test func gapsBoundariesAndOtherTracksGetNoVoice() {
        #expect(lines.voice(ofLine: 3) == nil)   // in a gap
        #expect(lines.voice(ofLine: 4) == nil)   // Me track
        #expect(lines.voice(ofLine: 5) == nil)   // touching a turn's end is no overlap
        #expect(lines.voice(ofLine: 99) == nil)  // no such line
    }

    @Test func aZeroLengthLineTakesTheTurnItIsIn() {
        #expect(lines.voice(ofLine: 6) == VoiceKey(track: .others, cluster: 1))
    }

    @Test func anEqualSplitGoesToTheLowerCluster() {
        #expect(lines.voice(ofLine: 7) == VoiceKey(track: .others, cluster: 0))
    }

    @Test func voicesAreNumberedByFirstLine() {
        #expect(lines.names == [0: "Voice 1", 1: "Voice 2", 2: "Voice 1", 6: "Voice 2", 7: "Voice 1"])
        #expect(lines.lines(of: VoiceKey(track: .others, cluster: 1)) == [1, 6])
        // Cluster 1 speaking first becomes Voice 1.
        let swapped = LineVoices(transcript: [VoiceFixtures.seg(5, 8), VoiceFixtures.seg(0, 5)],
                                 voices: VoiceFixtures.voices(VoiceFixtures.turns))
        #expect(swapped.names == [0: "Voice 1", 1: "Voice 2"])
        #expect(swapped.label(of: VoiceKey(track: .others, cluster: 1)) == "Voice 1")
    }

    @Test func aVoiceWithNoLinesHasNoLabel() {
        let one = LineVoices(transcript: [VoiceFixtures.seg(0, 5)], voices: VoiceFixtures.voices(VoiceFixtures.turns))
        #expect(one.keys == [VoiceKey(track: .others, cluster: 0)])
        #expect(one.label(of: VoiceKey(track: .others, cluster: 1)) == nil)
    }

    @Test func noVoicesFileMeansNoVoices() {
        let none = LineVoices(transcript: VoiceFixtures.transcript, voices: nil)
        #expect(none.names.isEmpty && none.keys.isEmpty)
    }

    @Test func roomTurnsLabelRoomLines() {
        let room = LineVoices(transcript: [VoiceFixtures.seg(0, 5, .room), VoiceFixtures.seg(0, 5, .others)],
                              voices: VoiceFixtures.voices(VoiceFixtures.turns, track: .room))
        #expect(room.names == [0: "Voice 1"])
    }
}

@Suite("Voices: cluster mean")
struct ClusterMeanTests {
    @Test func meanOfUnitVectorsNormalised() throws {
        let m = try VoiceClusters.mean([VoiceFixtures.e([2, 0]), VoiceFixtures.e([0, 1])])
        #expect(m.model == VoiceFixtures.model)
        #expect(abs(m.vector[0] - 0.70710677) < 1e-5 && abs(m.vector[1] - 0.70710677) < 1e-5)
    }

    @Test func meanOfOneIsItsUnitVector() throws {
        #expect(try VoiceClusters.mean([VoiceFixtures.e([0, 3])]).vector == [0, 1])
    }

    @Test func guardEmptyOrInvalid() {
        #expect(throws: VoiceMatchError.invalidEmbedding) { try VoiceClusters.mean([]) }
        #expect(throws: VoiceMatchError.invalidEmbedding) {
            try VoiceClusters.mean([VoiceFixtures.e([1, 0]), VoiceFixtures.e([0, 0])])
        }
        #expect(throws: VoiceMatchError.invalidEmbedding) { try VoiceClusters.mean([VoiceFixtures.e([.nan, 1])]) }
    }

    @Test func guardMixedModelsAndLengths() {
        #expect(throws: VoiceMatchError.modelMismatch(expected: VoiceFixtures.model, found: "other@1")) {
            try VoiceClusters.mean([VoiceFixtures.e([1, 0]), VoiceFixtures.e([0, 1], model: "other@1")])
        }
        #expect(throws: VoiceMatchError.dimensionMismatch(expected: 2, found: 3)) {
            try VoiceClusters.mean([VoiceFixtures.e([1, 0]), VoiceFixtures.e([0, 1, 0])])
        }
    }

    @Test func clusterEmbeddingUsesEveryTurnOfTheCluster() throws {
        let v = VoiceFixtures.voices(VoiceFixtures.turns)
        let c0 = try v.meanEmbedding(of: VoiceKey(track: .others, cluster: 0))
        #expect(c0 == (try VoiceClusters.mean([VoiceFixtures.turns[0].embedding, VoiceFixtures.turns[2].embedding])))
        #expect(throws: VoiceMatchError.invalidEmbedding) {
            try v.meanEmbedding(of: VoiceKey(track: .others, cluster: 7))
        }
    }
}

@Suite("Voices: suggestions")
struct VoiceSuggestionTests {
    func suggest(_ current: SpeakerAssignments?, voices: MeetingVoices? = VoiceFixtures.voices(VoiceFixtures.turns),
                 book: PersonaBook? = nil) throws -> [VoiceSuggestion] {
        let meeting = PipelineFixtures.meeting(attendees: ["Priya Raman", "Sam Lee"])
        return TagSuggester.suggestions(for: meeting, transcript: VoiceFixtures.transcript, current: current,
                                        book: try book ?? VoiceFixtures.book(), history: [], voices: voices).voices
    }

    @Test func aVoiceThatSoundsLikeAPersonIsSuggested() throws {
        let s = try suggest(nil)
        #expect(s.count == 1)
        let first = try #require(s.first)
        #expect(first.voice == VoiceKey(track: .others, cluster: 0))
        #expect(first.label == "Voice 1")
        #expect(first.personaID == "p-00000001")
        #expect(first.name == "Priya Raman")
        #expect(first.lines == [0, 2, 7])
        #expect(first.similarity > 0.9)
    }

    @Test func linesAlreadyTaggedAreLeftOut() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [2], to: "p-00000002", in: VoiceFixtures.transcript)
        #expect(try suggest(a).first?.lines == [0, 7])
        try a.assign(lines: [0, 7], to: "p-00000002", in: VoiceFixtures.transcript)
        #expect(try suggest(a).isEmpty)
    }

    @Test func noSuggestionWhenTheTrackIsAlreadyThatPerson() throws {
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        #expect(try suggest(a).isEmpty)
    }

    @Test func noSuggestionWithoutVoicesOrSamples() throws {
        #expect(try suggest(nil, voices: nil).isEmpty)
        #expect(try suggest(nil, book: PersonaFixtures.book()).isEmpty)   // nobody has samples
    }

    @Test func acceptingTagsTheVoicesLinesOnly() throws {
        let s = try #require(try suggest(nil).first)
        let a = try TagSuggestions(tracks: [], people: [], voices: [s])
            .applying(s, to: SpeakerAssignments(), transcript: VoiceFixtures.transcript)
        #expect(a.tracks.isEmpty)
        #expect(a.lines.map(\.index) == [0, 2, 7])
        #expect(a.lines.allSatisfy { $0.personaID == "p-00000001" })
    }
}

@Suite("Voices: enrolment on save")
struct VoiceEnrolmentOnSaveTests {
    let voices = VoiceFixtures.voices(VoiceFixtures.turns)

    func enrol(_ a: SpeakerAssignments, book: PersonaBook? = nil, transcript: [TranscriptSegment] = VoiceFixtures.transcript,
               voices: MeetingVoices? = nil) throws -> (book: PersonaBook, problems: [VoiceEnrolmentProblem]) {
        VoiceEnrolment.enrolMeeting("m-1", transcript: transcript, assignments: a, voices: voices ?? self.voices,
                                    book: try book ?? VoiceFixtures.book())
    }

    @Test func aLineTagEnrolsOneSamplePerVoice() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [1, 6], to: "p-00000002", in: VoiceFixtures.transcript)
        let (book, problems) = try enrol(a)
        #expect(problems.isEmpty)
        let sam = try #require(book.persona("p-00000002"))
        let fresh = sam.voiceSamples.filter { $0.meetingID == "m-1" }
        #expect(fresh.count == 1)
        #expect(fresh[0].segmentIndex == 1)
        // Lines 1 and 6 lie in turns 1 and 3 of cluster 1.
        #expect(fresh[0].embedding == (try VoiceClusters.mean([VoiceFixtures.turns[1].embedding,
                                                               VoiceFixtures.turns[3].embedding])))
        #expect(sam.voiceSamples.contains { $0.meetingID == "old" })            // earlier meetings kept
        #expect(book.persona("p-00000001") == (try VoiceFixtures.book().persona("p-00000001")))
    }

    @Test func untaggedLinesAndATrackTagOverSeveralVoicesEnrolNothing() throws {
        let before = try VoiceFixtures.book()
        #expect(try enrol(SpeakerAssignments()).book == before)
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        #expect(try enrol(a).book == before)     // two voices on the track: whose is whose is unknown
    }

    @Test func aTrackTagOverOneVoiceEnrols() throws {
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        let oneVoice = VoiceFixtures.voices([VoiceFixtures.turn(0, 12, 0, [1, 0.1, 0])])
        let book = try enrol(a, voices: oneVoice).book
        let fresh = try #require(book.persona("p-00000001")).voiceSamples.filter { $0.meetingID == "m-1" }
        #expect(fresh.map(\.segmentIndex) == [0])
    }

    @Test func savingAgainReplacesThisMeetingsSamples() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [1], to: "p-00000002", in: VoiceFixtures.transcript)
        let once = try enrol(a).book
        let twice = try enrol(a, book: once).book
        #expect(once == twice)
        let untagged = try enrol(SpeakerAssignments(), book: once).book
        #expect(untagged == (try VoiceFixtures.book()))
    }

    @Test func guardAPersonaWithAnotherModelIsReportedAndTheRestEnrolled() throws {
        var book = try VoiceFixtures.book()
        var sam = try #require(book.persona("p-00000002"))
        sam.voiceSamples = [VoiceSample(meetingID: "old", segmentIndex: 0, embedding: VoiceFixtures.e([0, 1, 0], model: "other@1"))]
        book.replace(sam)
        var a = SpeakerAssignments()
        try a.assign(lines: [1], to: "p-00000002", in: VoiceFixtures.transcript)
        try a.assign(lines: [0], to: "p-00000001", in: VoiceFixtures.transcript)
        let (out, problems) = try enrol(a, book: book)
        #expect(problems == [.rejected(personaID: "p-00000002", name: "Sam Lee",
                                       reason: .modelMismatch(expected: "other@1", found: VoiceFixtures.model))])
        #expect(out.persona("p-00000002") == sam)
        #expect(out.persona("p-00000001")?.voiceSamples.contains { $0.meetingID == "m-1" } == true)
    }

    @Test func meCanBeEnrolledFromATaggedRoomLine() throws {
        let room = [VoiceFixtures.seg(0, 5, .room)]
        var a = SpeakerAssignments()
        try a.assign(lines: [0], to: Persona.meID, in: room)
        let out = try enrol(a, transcript: room, voices: VoiceFixtures.voices(VoiceFixtures.turns, track: .room)).book
        #expect(out.me.voiceSamples.map(\.meetingID) == ["m-1"])
    }
}

@Suite("Voices: saving tags in Who spoke")
struct VoiceSaveTagsTests {
    static func meeting(_ root: TempRoot) throws -> (MeetingStore, PersonaDirectory, Meeting) {
        let store = MeetingStore(root: root.url)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(attendees: nil), in: store)
        try store.saveTranscript(VoiceFixtures.transcript, id: m.id)
        try store.saveVoices(VoiceFixtures.voices(VoiceFixtures.turns), id: m.id)
        try PersonaStore(root: root.url).save(try VoiceFixtures.book())
        return (store, PersonaDirectory(store: store, timeZone: PipelineFixtures.utc), m)
    }

    @Test("Functional: saving with voice recognition on enrols the tagged voice into personas.json")
    func savingEnrols() throws {
        let root = try TempRoot()
        let (store, directory, m) = try Self.meeting(root)
        var a = SpeakerAssignments()
        try a.assign(lines: [1, 6], to: "p-00000002", in: VoiceFixtures.transcript)
        let problems = try directory.saveAssignments(a, meetingID: m.id, enrolVoices: true)
        #expect(problems.isEmpty)
        let saved = try PersonaStore(root: root.url).load()
        #expect(saved.persona("p-00000002")?.voiceSamples.map(\.meetingID) == ["old", m.id])
        #expect(try store.loadSpeakerAssignments(id: m.id) == a)
        let md = try PipelineFixtures.text(.transcriptMarkdown, m.id, store)
        #expect(md.contains("**[00:00] Voice 1:** words"))
        #expect(md.contains("**[00:04] Sam Lee:** words"))
    }

    @Test("Saving with voice recognition off leaves the persona book alone")
    func savingWithoutEnrolment() throws {
        let root = try TempRoot()
        let (_, directory, m) = try Self.meeting(root)
        var a = SpeakerAssignments()
        try a.assign(lines: [1], to: "p-00000002", in: VoiceFixtures.transcript)
        #expect(try directory.saveAssignments(a, meetingID: m.id).isEmpty)
        #expect(try PersonaStore(root: root.url).load() == (try VoiceFixtures.book()))
    }

    @Test("Guard: an unreadable voices.json is reported, and the tags are still saved")
    func unreadableVoices() throws {
        let root = try TempRoot()
        let (store, directory, m) = try Self.meeting(root)
        try Data("{".utf8).write(to: try store.url(for: .voicesJSON, meetingID: m.id))
        var a = SpeakerAssignments()
        try a.assign(lines: [1], to: "p-00000002", in: VoiceFixtures.transcript)
        let problems = try directory.saveAssignments(a, meetingID: m.id, enrolVoices: true)
        #expect(problems.count == 1)
        guard case .unreadableVoices = problems.first else { Issue.record("expected unreadableVoices"); return }
        #expect(try store.loadSpeakerAssignments(id: m.id) == a)
        #expect(try PersonaStore(root: root.url).load() == (try VoiceFixtures.book()))
    }
}

@Suite("Voices: voices.json")
struct VoicesFileTests {
    let voices = VoiceFixtures.voices([VoiceFixtures.turn(0, 5, 0), VoiceFixtures.turn(5, 9.5, 1, [0, 1, 0])],
                                      failures: [VoiceFailure(track: .room, message: "Model missing")])

    @Test func roundTripsInTheMeetingFolder() throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: store)
        #expect(try store.loadVoices(id: m.id) == nil)
        try store.saveVoices(voices, id: m.id)
        #expect(try store.loadVoices(id: m.id) == voices)
        #expect(MeetingFile.voicesJSON.fileName == "voices.json")
        let text = try PipelineFixtures.text(.voicesJSON, m.id, store)
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(text.contains("\"cluster\" : 1"))
    }

    @Test func guardNewerSchemaVersion() throws {
        let data = Data(#"{"schemaVersion": 2, "model": "x", "tracks": [], "failures": []}"#.utf8)
        #expect(throws: PersonaError.unsupportedSchemaVersion(file: "voices.json", found: 2, supported: 1)) {
            try MeetingVoices.decode(data)
        }
    }

    @Test(arguments: [
        #"{"model": "fake-voice@1", "tracks": [{"track": "radio", "turns": []}]}"#,
        #"{"model": "fake-voice@1", "tracks": [{"track": "others", "turns": [{"start": 5, "end": 5, "cluster": 0, "embedding": {"model": "fake-voice@1", "vector": [1]}}]}]}"#,
        #"{"model": "fake-voice@1", "tracks": [{"track": "others", "turns": [{"start": 0, "end": 5, "cluster": -1, "embedding": {"model": "fake-voice@1", "vector": [1]}}]}]}"#,
        #"{"model": "fake-voice@1", "tracks": [{"track": "others", "turns": [{"start": 0, "end": 5, "cluster": 0, "embedding": {"model": "other@1", "vector": [1]}}]}]}"#,
        #"{"model": "fake-voice@1", "tracks": [{"track": "others", "turns": [{"start": 0, "end": 5, "cluster": 0, "embedding": {"model": "fake-voice@1", "vector": []}}]}]}"#,
        #"{"model": "fake-voice@1", "tracks": [{"track": "others", "turns": []}, {"track": "others", "turns": []}]}"#,
        #"{"model": 3}"#,
    ])
    func guardInvalidFile(_ json: String) {
        #expect(throws: MeetingVoices.Invalid.self) { try MeetingVoices.decode(Data(json.utf8)) }
    }

    @Test func aCorruptFileIsAStoreError() throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: store)
        try Data("{".utf8).write(to: try store.url(for: .voicesJSON, meetingID: m.id))
        #expect {
            try store.loadVoices(id: m.id)
        } throws: { error in
            guard case StoreError.corrupt(_, .voicesJSON, _) = error else { return false }
            return true
        }
    }
}

@Suite("Voices: names in the transcript")
struct VoiceAttributionTests {
    let transcript = [VoiceFixtures.seg(0, 5), VoiceFixtures.seg(5, 8), VoiceFixtures.seg(8, 9, .me)]
    var voiceNames: [Int: String] {
        LineVoices(transcript: transcript, voices: VoiceFixtures.voices(VoiceFixtures.turns)).names
    }

    @Test func untaggedLinesShowTheirVoice() throws {
        let a = SpeakerAttribution(transcript: transcript, assignments: nil, book: try PersonaFixtures.book(),
                                   baseNames: [:], voiceNames: voiceNames)
        #expect(a.names == ["Voice 1", "Voice 2", "Me"])
        #expect(!a.isTrivial)
        #expect(a.participants.map(\.name) == ["Voice 1", "Voice 2", "Me"])
        #expect(a.participants[0].personaID == nil)
    }

    @Test func tagsAndCalendarNamesWinOverVoices() throws {
        var tags = SpeakerAssignments()
        try tags.assign(lines: [1], to: "p-00000002", in: transcript)
        let a = SpeakerAttribution(transcript: transcript, assignments: tags, book: try PersonaFixtures.book(),
                                   baseNames: [:], voiceNames: voiceNames)
        #expect(a.names == ["Voice 1", "Sam Lee", "Me"])
        tags.assignTrack(.others, to: "p-00000001")
        let b = SpeakerAttribution(transcript: transcript, assignments: tags, book: try PersonaFixtures.book(),
                                   baseNames: [:], voiceNames: voiceNames)
        #expect(b.names == ["Priya Raman", "Sam Lee", "Me"])
        let c = SpeakerAttribution(transcript: transcript, assignments: nil, book: try PersonaFixtures.book(),
                                   baseNames: [.others: "Advisor"], voiceNames: voiceNames)
        #expect(c.names == ["Advisor", "Advisor", "Me"])
    }

    @Test func transcriptMarkdownShowsVoices() throws {
        let md = MeetingTranscript.markdown(meeting: PipelineFixtures.meeting(attendees: nil), transcript: transcript,
                                            assignments: nil, book: try PersonaFixtures.book(),
                                            voices: VoiceFixtures.voices(VoiceFixtures.turns),
                                            timeZone: PipelineFixtures.utc)
        #expect(md.contains("**[00:00] Voice 1:** words"))
        #expect(md.contains("**[00:05] Voice 2:** words"))
    }
}

@Suite("Voices: determinism")
struct VoiceDeterminismTests {
    @Test func theSameVoicesGiveTheSameBytesNamesAndSuggestions() throws {
        let shuffled = MeetingVoices(model: VoiceFixtures.model,
                                     tracks: [TrackVoices(track: .others, turns: VoiceFixtures.turns.reversed())],
                                     failures: [])
        let ordered = VoiceFixtures.voices(VoiceFixtures.turns)
        #expect(try MeetingVoices.encode(shuffled) == MeetingVoices.encode(ordered))
        #expect(try MeetingVoices.decode(MeetingVoices.encode(shuffled)) == MeetingVoices.decode(MeetingVoices.encode(ordered)))
        let t = VoiceFixtures.transcript
        #expect(LineVoices(transcript: t, voices: shuffled) == LineVoices(transcript: t, voices: ordered))
        let meeting = PipelineFixtures.meeting()
        let book = try VoiceFixtures.book()
        let reversedBook = PersonaBook(personas: book.personas.reversed())
        let s1 = TagSuggester.suggestions(for: meeting, transcript: t, current: nil, book: book, history: [],
                                          voices: shuffled)
        let s2 = TagSuggester.suggestions(for: meeting, transcript: t, current: nil, book: reversedBook, history: [],
                                          voices: ordered)
        #expect(s1.voices == s2.voices)
        var a = SpeakerAssignments()
        try a.assign(lines: [1], to: "p-00000002", in: t)
        let e1 = VoiceEnrolment.enrolMeeting("m", transcript: t, assignments: a, voices: shuffled, book: book)
        let e2 = VoiceEnrolment.enrolMeeting("m", transcript: t, assignments: a, voices: ordered, book: book)
        #expect(e1.book == e2.book)
    }
}
