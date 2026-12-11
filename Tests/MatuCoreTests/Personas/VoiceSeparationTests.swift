import Foundation
import Testing
@testable import MatuCore

/// Telling people apart: a wrong sample does not count towards a voice,
/// suggestions keep to the people present, samples leave out short and odd
/// turns, and a leave-one-out check measures how well the book separates
/// people. Fake three-number embeddings only: no model ships.
@Suite("Voices: telling people apart")
struct VoiceSeparationTests {
    static let model = VoiceMatchingTests.model
    static func persona(_ id: String, _ vectors: [[Float]]) -> Persona {
        VoiceMatchingTests.persona(id, vectors)
    }

    /// Four samples of Priya and one of Sam's voice, wrongly tagged as her.
    static let priyaWithSam = persona("p-1", [[1, 0, 0], [1, 0, 0], [1, 0, 0], [1, 0, 0], [0.6, 0.8, 0]])
    static let samsVoice: [Float] = [0.6, 0.8, 0]

    // MARK: A wrong sample does not count towards the voice

    @Test func aSampleUnlikeTheRestIsLeftOutOfThePersonsVoice() throws {
        let v = try #require(VoiceMatcher.voice(of: Self.priyaWithSam, model: Self.model, dimension: 3))
        #expect(v == [1, 0, 0])
        let plain = try #require(VoiceMatcher.voice(of: Self.priyaWithSam, model: Self.model, dimension: 3,
                                                    trimming: false))
        #expect(plain[1] > 0.1)   // without trimming, Sam's sample pulls her voice towards his
    }

    @Test func sameOddSamplesAsThePeopleList() {
        let flagged = VoiceSampleReview.rows(Self.priyaWithSam, meetings: []).filter(\.isOdd).map(\.segmentIndex)
        let left = Self.priyaWithSam.voiceSamples.indices.filter {
            VoiceSampleReview.oddMask(Self.priyaWithSam.voiceSamples)[$0]
        }.map { Self.priyaWithSam.voiceSamples[$0].segmentIndex }
        #expect(flagged == [4])
        #expect(left == flagged)
    }

    @Test func samsVoiceIsNoLongerTakenForPriya() throws {
        // Sam is not in the book, so only Priya's wrong sample could name him.
        let trimmed = try VoiceMatcher().match(VoiceEmbedding(model: Self.model, vector: Self.samsVoice),
                                               among: [Self.priyaWithSam])
        #expect(trimmed == nil)
        var plain = try VoiceMatcher()
        plain.trimming = false
        #expect(try plain.match(VoiceEmbedding(model: Self.model, vector: Self.samsVoice),
                                among: [Self.priyaWithSam])?.personaID == "p-1")
    }

    @Test func withFewerThanThreeSamplesNothingIsLeftOut() throws {
        let two = Self.persona("p-1", [[1, 0, 0], [0, 1, 0]])
        let v = try #require(VoiceMatcher.voice(of: two, model: Self.model, dimension: 3))
        #expect(abs(v[0] - v[1]) < 1e-6 && v[0] > 0.7)
    }

    @Test func trimmingDoesNotDependOnSampleOrder() throws {
        var shuffled = Self.priyaWithSam
        shuffled.voiceSamples.reverse()
        #expect(VoiceMatcher.voice(of: shuffled, model: Self.model, dimension: 3)
            == VoiceMatcher.voice(of: Self.priyaWithSam, model: Self.model, dimension: 3))
    }

    @Test func theRosterUsesTheTrimmedVoice() throws {
        // Only Priya is marked present, and neither voice is hers. Her wrong
        // sample used to make the first voice score 0.73 against her.
        let voices = MeetingVoices(model: Self.model, tracks: [TrackVoices(track: .others, turns: [
            SpeakerTurn(start: 0, end: 5, cluster: 0, embedding: VoiceEmbedding(model: Self.model, vector: Self.samsVoice)),
            SpeakerTurn(start: 5, end: 9, cluster: 1, embedding: VoiceEmbedding(model: Self.model, vector: [0, 0, 1])),
        ])], failures: [])
        let book = PersonaBook(personas: [Self.priyaWithSam])
        #expect(RosterMatcher.match(voices: voices, track: .others, present: ["p-1"], book: book).isEmpty)
        var plain = try VoiceMatcher()
        plain.trimming = false
        #expect(RosterMatcher.match(voices: voices, track: .others, present: ["p-1"], book: book, matcher: plain)
            == [VoiceKey(track: .others, cluster: 0): "p-1"])
    }

    // MARK: Suggestions keep to the people present

    func suggest(present: [String]?) throws -> [VoiceSuggestion] {
        var meeting = PipelineFixtures.meeting(attendees: ["Priya Raman", "Sam Lee"])
        meeting.present = present
        return TagSuggester.suggestions(for: meeting, transcript: VoiceFixtures.transcript, current: nil,
                                        book: try VoiceFixtures.book(), history: [],
                                        voices: VoiceFixtures.voices(VoiceFixtures.turns)).voices
    }

    @Test func aPersonNotPresentIsNotSuggested() throws {
        #expect(try suggest(present: ["p-00000002"]).isEmpty)
        #expect(try suggest(present: ["me", "p-00000002"]).isEmpty)
    }

    @Test func aPersonPresentIsStillSuggested() throws {
        #expect(try suggest(present: ["p-00000001"]).map(\.personaID) == ["p-00000001"])
    }

    @Test func withoutAnAnswerEveryoneIsACandidate() throws {
        #expect(try suggest(present: nil).map(\.personaID) == ["p-00000001"])
        #expect(try suggest(present: []).map(\.personaID) == ["p-00000001"])
    }

    // MARK: Samples leave out short and odd turns

    static func turn(_ s: Double, _ e: Double, _ v: [Float]) -> SpeakerTurn {
        SpeakerTurn(start: s, end: e, cluster: 0, embedding: VoiceEmbedding(model: model, vector: v))
    }

    @Test func aShortTurnIsLeftOutWhenALongerOneExists() throws {
        let turns = [Self.turn(0, 4, [1, 0, 0]), Self.turn(4, 4.5, [0, 1, 0])]
        let e = try VoiceClusters.sampleMean(turns)
        #expect(e.vector == [1, 0, 0])
    }

    @Test func shortTurnsAreKeptWhenThereIsNothingLonger() throws {
        let turns = [Self.turn(0, 0.5, [1, 0, 0]), Self.turn(1, 1.6, [0, 1, 0])]
        let e = try VoiceClusters.sampleMean(turns)
        #expect(e == (try VoiceClusters.mean(turns.map(\.embedding))))
    }

    @Test func aTurnUnlikeTheRestIsLeftOut() throws {
        let turns = [Self.turn(0, 3, [1, 0, 0]), Self.turn(3, 6, [1, 0, 0]), Self.turn(6, 9, [1, 0, 0]),
                     Self.turn(9, 12, [0.6, 0.8, 0])]
        #expect(try VoiceClusters.sampleMean(turns).vector == [1, 0, 0])
    }

    @Test func sampleMeanGuardsMatchMean() {
        #expect(throws: VoiceMatchError.invalidEmbedding) { try VoiceClusters.sampleMean([]) }
        #expect(throws: VoiceMatchError.self) {
            try VoiceClusters.sampleMean([Self.turn(0, 3, [1, 0, 0]),
                                          SpeakerTurn(start: 3, end: 6, cluster: 0,
                                                      embedding: VoiceEmbedding(model: "other@1", vector: [1, 0, 0]))])
        }
    }

    @Test func enrollingATaggedVoiceLeavesOutItsOddTurn() throws {
        let turns = [Self.turn(0, 3, [1, 0, 0]), Self.turn(3, 6, [1, 0, 0]), Self.turn(6, 9, [1, 0, 0]),
                     Self.turn(9, 12, [0.6, 0.8, 0])]
        let voices = MeetingVoices(model: Self.model, tracks: [TrackVoices(track: .others, turns: turns)], failures: [])
        let transcript = turns.map { TranscriptSegment(start: $0.start, end: $0.end, speaker: .others, text: "words") }
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-1")
        let book = PersonaBook(personas: [Self.persona("p-1", [])])
        let out = VoiceEnrolment.enrolMeeting("m-1", transcript: transcript, assignments: a, voices: voices, book: book)
        #expect(out.problems.isEmpty)
        #expect(out.book.persona("p-1")?.voiceSamples.map(\.embedding.vector) == [[1, 0, 0]])
    }

    // MARK: Measuring how well the book separates people

    @Test func leaveOneOutCountsRightWrongAndUnsure() throws {
        let priya = Self.persona("p-1", [[1, 0, 0], [0.99, 0.1, 0], [0.98, 0, 0.1]])
        let sam = Self.persona("p-2", [[0, 1, 0], [0.1, 0.99, 0], [0, 0.98, 0.1]])
        let r = VoiceSeparation.check(PersonaBook(personas: [priya, sam]))
        #expect(r.trimmed == VoiceSeparation.Tally(right: 6, wrong: 0, unsure: 0))
        #expect(r.people == 2)
        #expect(r.closestPairs.map(\.a) == ["p-1"] && r.closestPairs.map(\.b) == ["p-2"])
    }

    @Test func aSampleThatSoundsLikeSomeoneElseIsNamed() throws {
        let sam = Self.persona("p-2", [Self.samsVoice, [0.62, 0.78, 0]])
        let r = VoiceSeparation.check(PersonaBook(personas: [Self.priyaWithSam, sam]))
        #expect(r.misfits == [VoiceSeparation.Misfit(personaID: "p-1", meetingID: "m", segmentIndex: 4,
                                                     soundsLike: "p-2")])
        #expect(r.trimmed.wrong == 1)
    }

    @Test func checkIsDeterministicAndIgnoresPeopleWithOneSample() {
        let book = PersonaBook(personas: [Self.priyaWithSam, Self.persona("p-2", [Self.samsVoice]),
                                          Self.persona("p-3", [])])
        let a = VoiceSeparation.check(book)
        let b = VoiceSeparation.check(PersonaBook(personas: book.personas.reversed()))
        #expect(a == b)
        #expect(a.people == 1)
        #expect(a.trimmed.total == 5)
    }
}
