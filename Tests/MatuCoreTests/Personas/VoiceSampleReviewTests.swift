import Foundation
import Testing
@testable import MatuCore

/// Finding and removing a voice sample that belongs to someone else.
/// Fake embeddings only; meetings and people are made up.
@Suite("Voice samples: review and removal")
struct VoiceSampleReviewTests {
    typealias F = VoiceFixtures
    static let priya = "p-00000001"
    static let sam = "p-00000002"

    static func meeting(_ id: String, day: Int) -> Meeting {
        PipelineFixtures.meeting(id: id, createdAt: Date(timeIntervalSince1970: 1_796_000_000 + Double(day) * 86_400))
    }

    static func sample(_ meeting: String, _ v: [Float], line: Int = 0) -> VoiceSample {
        VoiceSample(meetingID: meeting, segmentIndex: line, embedding: F.e(v))
    }

    /// Priya with three samples that agree and one ("m-d") that is someone else.
    static func priyaWithAStranger() throws -> Persona {
        var p = try #require(try PersonaFixtures.book().persona(priya))
        p.voiceSamples = [sample("m-a", [1, 0, 0]), sample("m-b", [1, 0.1, 0]),
                          sample("m-c", [0.95, 0, 0.1]), sample("m-d", [0, 1, 0])]
        return p
    }

    static let meetings = [meeting("m-a", day: 1), meeting("m-b", day: 2), meeting("m-c", day: 3), meeting("m-d", day: 4)]

    // MARK: Listing and flagging

    @Test func aSampleUnlikeTheOthersIsFlaggedAndListedFirst() throws {
        let rows = VoiceSampleReview.rows(try Self.priyaWithAStranger(), meetings: Self.meetings)
        #expect(rows.map(\.meetingID) == ["m-d", "m-c", "m-b", "m-a"])   // the odd one, then newest first
        #expect(rows.map(\.isOdd) == [true, false, false, false])
        #expect(rows[0].meeting?.id == "m-d")
        #expect(try #require(rows[0].fit) < 0.1)
        #expect(rows.dropFirst().allSatisfy { ($0.fit ?? 0) > 0.8 })
    }

    @Test func withFewerThanThreeSamplesNothingIsFlagged() throws {
        var p = try Self.priyaWithAStranger()
        p.voiceSamples = [Self.sample("m-a", [1, 0, 0]), Self.sample("m-d", [0, 1, 0])]
        let rows = VoiceSampleReview.rows(p, meetings: Self.meetings)
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { !$0.isOdd && $0.fit == nil })   // two disagree; which is wrong is unknown
    }

    @Test func aSampleFromADeletedMeetingIsListedLastWithNoMeeting() throws {
        // m-a is deleted; the odd sample still comes first, since it is the one to act on.
        let rows = VoiceSampleReview.rows(try Self.priyaWithAStranger(), meetings: Array(Self.meetings.dropFirst()))
        #expect(rows.map(\.meetingID) == ["m-d", "m-c", "m-b", "m-a"])
        #expect(rows.last?.meeting == nil)
        #expect(rows.last?.isOdd == false)
    }

    @Test func signatureRecordingsAreComparedButNotListed() throws {
        var me = try PersonaFixtures.book().me
        me.voiceSamples = [VoiceSample(meetingID: VoiceSignature.meetingID, segmentIndex: 0, embedding: F.e([1, 0, 0])),
                           VoiceSample(meetingID: VoiceSignature.meetingID, segmentIndex: 1, embedding: F.e([1, 0.1, 0])),
                           Self.sample("m-a", [1, 0, 0.1]), Self.sample("m-d", [0, 1, 0])]
        let rows = VoiceSampleReview.rows(me, meetings: Self.meetings)
        #expect(rows.map(\.meetingID) == ["m-d", "m-a"])
        #expect(rows.map(\.isOdd) == [true, false])
    }

    @Test func rowsDoNotDependOnInputOrder() throws {
        var p = try Self.priyaWithAStranger()
        let a = VoiceSampleReview.rows(p, meetings: Self.meetings)
        p.voiceSamples.reverse()
        #expect(VoiceSampleReview.rows(p, meetings: Self.meetings.reversed()) == a)
        #expect(VoiceSampleReview.rows(p, meetings: Self.meetings) == a)
    }

    // MARK: Removing samples

    @Test func forgettingAVoiceEmptiesOnlyThatPerson() throws {
        let book = try F.book()
        let out = VoiceSampleReview.forgetting(Self.sam, in: book)
        #expect(out.persona(Self.sam)?.voiceSamples.isEmpty == true)
        #expect(out.persona(Self.priya) == book.persona(Self.priya))
        #expect(VoiceSampleReview.forgetting("p-missing", in: book) == book)
        #expect(VoiceSampleReview.forgetting(Persona.meID, in: book) == VoiceSignature.forget(in: book))
    }

    @Test func removingOneSampleLeavesTheRest() throws {
        var book = try F.book()
        book.replace(try Self.priyaWithAStranger())
        let out = VoiceSampleReview.removing(meetingID: "m-d", segmentIndex: 0, from: Self.priya, in: book)
        #expect(out.persona(Self.priya)?.voiceSamples.map(\.meetingID) == ["m-a", "m-b", "m-c"])
        #expect(out.persona(Self.sam) == book.persona(Self.sam))
    }

    // MARK: Untagging the voice a sample came from

    @Test func untaggingAVoiceClearsOnlyThatVoicesLinesForThatPerson() throws {
        let voices = F.voices(F.turns)
        var a = SpeakerAssignments()
        try a.assign(lines: [1, 6], to: Self.priya, in: F.transcript)   // cluster 1: wrongly Priya
        try a.assign(lines: [0], to: Self.priya, in: F.transcript)      // cluster 0: rightly Priya
        let out = try #require(VoiceSampleReview.untagging(Self.priya, voiceOfLine: 1, in: a,
                                                           transcript: F.transcript, voices: voices))
        #expect(out.lines.map(\.index) == [0])
        // Saving it gives Priya no sample of cluster 1.
        let book = VoiceEnrolment.enrolMeeting("m-1", transcript: F.transcript, assignments: out,
                                               voices: voices, book: try F.book()).book
        let fresh = try #require(book.persona(Self.priya)).voiceSamples.filter { $0.meetingID == "m-1" }
        #expect(fresh.map(\.segmentIndex) == [0])
    }

    @Test func untaggingClearsATrackTagThatHeldOnlyThatVoice() throws {
        let oneVoice = F.voices([F.turn(0, 12, 0, [0, 1, 0])])
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: Self.priya)
        let out = try #require(VoiceSampleReview.untagging(Self.priya, voiceOfLine: 0, in: a,
                                                           transcript: F.transcript, voices: oneVoice))
        #expect(out.tracks[.others] == nil)
    }

    @Test func aTrackTagOverSeveralVoicesIsKept() throws {
        // It never gave a sample, and clearing it would unname the other voices.
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: Self.priya)
        try a.assign(lines: [1], to: Self.priya, in: F.transcript)
        let out = try #require(VoiceSampleReview.untagging(Self.priya, voiceOfLine: 1, in: a,
                                                           transcript: F.transcript, voices: F.voices(F.turns)))
        #expect(out.tracks[.others] == Self.priya)
        #expect(out.lines.isEmpty)
    }

    @Test("Guard: a line with no voice gives nil, so the caller removes the sample directly")
    func guardLineWithoutVoice() throws {
        let a = SpeakerAssignments()
        #expect(VoiceSampleReview.untagging(Self.priya, voiceOfLine: 3, in: a, transcript: F.transcript,
                                            voices: F.voices(F.turns)) == nil)
        #expect(VoiceSampleReview.untagging(Self.priya, voiceOfLine: 99, in: a, transcript: F.transcript,
                                            voices: F.voices(F.turns)) == nil)
    }

    // MARK: Saving tags with Recognise voices off

    @Test func pruningDropsASampleWhoseTagWasRemovedAndAddsNothing() throws {
        let voices = F.voices(F.turns)
        var tagged = SpeakerAssignments()
        try tagged.assign(lines: [1], to: Self.priya, in: F.transcript)
        try tagged.assign(lines: [0], to: Self.sam, in: F.transcript)
        let learnt = VoiceEnrolment.enrolMeeting("m-1", transcript: F.transcript, assignments: tagged,
                                                 voices: voices, book: try F.book()).book
        // The user moves cluster 1 from Priya to Sam with voices off.
        var fixed = SpeakerAssignments()
        try fixed.assign(lines: [0, 1], to: Self.sam, in: F.transcript)
        let out = VoiceEnrolment.pruneMeeting("m-1", transcript: F.transcript, assignments: fixed,
                                              voices: voices, book: learnt)
        #expect(out.persona(Self.priya)?.voiceSamples.contains { $0.meetingID == "m-1" } == false)
        #expect(out.persona(Self.priya)?.voiceSamples.contains { $0.meetingID == "old" } == true)
        // Sam keeps his cluster-0 sample and gains nothing for cluster 1.
        #expect(out.persona(Self.sam)?.voiceSamples.filter { $0.meetingID == "m-1" }
            == learnt.persona(Self.sam)?.voiceSamples.filter { $0.meetingID == "m-1" })
    }

    @Test func pruningKeepsASampleWhoseVoiceIsStillTagged() throws {
        let voices = F.voices(F.turns)
        var a = SpeakerAssignments()
        try a.assign(lines: [1], to: Self.priya, in: F.transcript)
        let learnt = VoiceEnrolment.enrolMeeting("m-1", transcript: F.transcript, assignments: a,
                                                 voices: voices, book: try F.book()).book
        // Tagging one more line of the same voice moves the group's first line.
        try a.assign(lines: [6], to: Self.priya, in: F.transcript)
        #expect(VoiceEnrolment.pruneMeeting("m-1", transcript: F.transcript, assignments: a,
                                            voices: voices, book: learnt) == learnt)
        #expect(VoiceEnrolment.pruneMeeting("m-1", transcript: F.transcript, assignments: a,
                                            voices: nil, book: learnt) == learnt)
    }

    @Test("Functional: fixing a tag with Recognise voices off removes the wrong sample from personas.json")
    func savingWithVoicesOffPrunes() throws {
        let root = try TempRoot()
        let (_, directory, m) = try VoiceSaveTagsTests.meeting(root)
        var wrong = SpeakerAssignments()
        try wrong.assign(lines: [1], to: Self.priya, in: F.transcript)
        try directory.saveAssignments(wrong, meetingID: m.id, enrolVoices: true)
        #expect(try PersonaStore(root: root.url).load().persona(Self.priya)?.voiceSamples.count == 2)
        var right = SpeakerAssignments()
        try right.assign(lines: [1], to: Self.sam, in: F.transcript)
        try directory.saveAssignments(right, meetingID: m.id, enrolVoices: false)
        let saved = try PersonaStore(root: root.url).load()
        #expect(saved == (try F.book()))   // Priya's wrong sample gone; Sam gains none with voices off
    }

    @Test("Functional: Not this person untags the voice in its meeting and removes the sample")
    func notThisPerson() throws {
        let root = try TempRoot()
        let (store, directory, m) = try VoiceSaveTagsTests.meeting(root)
        var wrong = SpeakerAssignments()
        try wrong.assign(lines: [1, 6], to: Self.priya, in: F.transcript)
        try directory.saveAssignments(wrong, meetingID: m.id, enrolVoices: true)
        let sample = try #require(try PersonaStore(root: root.url).load().persona(Self.priya)?
            .voiceSamples.first { $0.meetingID == m.id })
        try directory.notThisPerson(Self.priya, sample: sample, enrolVoices: true)
        #expect(try PersonaStore(root: root.url).load() == (try F.book()))
        #expect(try store.loadSpeakerAssignments(id: m.id)?.lines.isEmpty == true)
    }

    @Test("Functional: a sample from a deleted meeting is removed directly")
    func notThisPersonDeletedMeeting() throws {
        let root = try TempRoot()
        let (_, directory, _) = try VoiceSaveTagsTests.meeting(root)
        let old = try #require(try F.book().persona(Self.priya)?.voiceSamples.first)
        try directory.notThisPerson(Self.priya, sample: old, enrolVoices: true)
        #expect(try PersonaStore(root: root.url).load().persona(Self.priya)?.voiceSamples.isEmpty == true)
    }
}
