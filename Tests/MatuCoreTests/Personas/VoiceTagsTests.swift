import Foundation
import Testing
@testable import MatuCore

/// Tagging a whole voice at once in Who spoke. Fixtures from
/// `VoiceFixtures`: cluster 0 has lines 0, 2 and 7 and is "Voice 1"; cluster 1
/// has lines 1 and 6 and is "Voice 2".
@Suite("Voices: tagging a whole voice")
struct VoiceTagsTests {
    static let voices = VoiceFixtures.voices(VoiceFixtures.turns)
    static let transcript: [TranscriptSegment] = VoiceFixtures.transcript.enumerated().map { i, s in
        TranscriptSegment(start: s.start, end: s.end, speaker: s.speaker,
                          text: i == 2 ? "  the longest line of the first voice  " : "line \(i)")
    }
    static let lineVoices = LineVoices(transcript: transcript, voices: voices)
    static let first = VoiceKey(track: .others, cluster: 0)
    static let second = VoiceKey(track: .others, cluster: 1)

    func summaries(_ a: SpeakerAssignments = SpeakerAssignments()) -> [VoiceSummary] {
        Self.lineVoices.summaries(transcript: Self.transcript, assignments: a)
    }

    @Test func eachVoiceIsSummarisedInLabelOrder() throws {
        let s = summaries()
        #expect(s.map(\.label) == ["Voice 1", "Voice 2"])
        #expect(s.map(\.voice) == [Self.first, Self.second])
        #expect(s[0].lines == [0, 2, 7])
        #expect(s[1].lines == [1, 6])
        #expect(s[0].seconds == 5 + 7 + 4)       // lines 0-5, 5-12, 3-7
        #expect(s[1].seconds == 3 + 0)           // lines 4-7 and the zero-length 21-21
        #expect(s[0].sample == "the longest line of the first voice")
        #expect(s.allSatisfy { $0.tag == .none })
    }

    @Test("A voice's play button plays its sample line on its own track, then stops")
    func sampleClip() {
        let c = summaries()[0].clip(meetingID: "m-1")
        #expect(c == VoiceClip(meetingID: "m-1", start: 5, end: 12, track: .others))
    }

    @Test("Guard: a long sample line is cut to the clip limit, not played on")
    func sampleClipIsCapped() {
        let s = summaries()[0]
        let long = VoiceSummary(voice: s.voice, label: s.label, lines: s.lines, seconds: s.seconds,
                                sample: s.sample, sampleStart: 100, sampleEnd: 160, tag: s.tag)
        #expect(long.clip(meetingID: "m").end == 100 + VoiceClip.maxLength)
    }

    @Test("Guard: a zero-length sample line still gives a clip that ends where it starts")
    func zeroLengthSample() {
        let s = summaries()[0]
        let empty = VoiceSummary(voice: s.voice, label: s.label, lines: s.lines, seconds: s.seconds,
                                 sample: s.sample, sampleStart: 21, sampleEnd: 21, tag: s.tag)
        #expect(empty.clip(meetingID: "m").end == 21)
    }

    @Test("The same meeting gives the same clip every time")
    func clipIsDeterministic() {
        #expect(summaries().map { $0.clip(meetingID: "m") } == summaries().map { $0.clip(meetingID: "m") })
    }

    @Test func aSampleTieGoesToTheEarliestLine() {
        #expect(summaries()[1].sample == "line 1")
    }

    @Test func assigningAVoiceTagsEveryLineOfItAndNoOther() throws {
        var a = SpeakerAssignments()
        try a.assign(voice: Self.first, to: "p-00000001", lineVoices: Self.lineVoices, in: Self.transcript)
        var direct = SpeakerAssignments()
        try direct.assign(lines: [0, 2, 7], to: "p-00000001", in: Self.transcript)
        #expect(a == direct)
        #expect(a.tracks.isEmpty)
        #expect(summaries(a).map(\.tag) == [.person("p-00000001"), .none])
    }

    @Test func clearingAVoiceRemovesItsLineTagsOnly() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [0, 1, 2, 7], to: "p-00000002", in: Self.transcript)
        try a.assign(voice: Self.first, to: nil, lineVoices: Self.lineVoices, in: Self.transcript)
        #expect(a.lines.map(\.index) == [1])
    }

    @Test func aVoiceTaggedWithTwoPeopleShowsSeveral() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [0], to: "p-00000001", in: Self.transcript)
        try a.assign(lines: [2], to: "p-00000002", in: Self.transcript)
        #expect(summaries(a)[0].tag == .several)
        try a.assign(voice: Self.first, to: "p-00000002", lineVoices: Self.lineVoices, in: Self.transcript)
        #expect(summaries(a)[0].tag == .person("p-00000002"))
    }

    @Test func aVoicePartlyTaggedShowsSeveral() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [0], to: "p-00000001", in: Self.transcript)
        #expect(summaries(a)[0].tag == .several)
    }

    @Test func noVoicesMeansNoSummaries() {
        let none = LineVoices(transcript: Self.transcript, voices: nil)
        #expect(none.summaries(transcript: Self.transcript, assignments: SpeakerAssignments()).isEmpty)
    }

    @Test func determinism() throws {
        var a = SpeakerAssignments(), b = SpeakerAssignments()
        try a.assign(voice: Self.second, to: "p-00000002", lineVoices: Self.lineVoices, in: Self.transcript)
        try b.assign(voice: Self.second, to: "p-00000002", lineVoices: Self.lineVoices, in: Self.transcript)
        #expect(a == b)
        #expect(summaries(a) == summaries(b))
    }

    @Test("Guard: voices worked out for another transcript change nothing and throw")
    func guardOtherTranscript() throws {
        var a = SpeakerAssignments()
        let short = Array(Self.transcript.prefix(3))
        #expect(throws: PersonaError.lineOutOfRange(index: 7, count: 3)) {
            try a.assign(voice: Self.first, to: "p-00000001", lineVoices: Self.lineVoices, in: short)
        }
        #expect(a.isEmpty)
    }

    @Test("Guard: a voice with no lines changes nothing")
    func guardUnknownVoice() throws {
        var a = SpeakerAssignments()
        try a.assign(voice: VoiceKey(track: .room, cluster: 9), to: "p-00000001",
                     lineVoices: Self.lineVoices, in: Self.transcript)
        #expect(a.isEmpty)
    }

    @Test("Functional: tagging a voice and saving enrols one sample of that voice")
    func taggingAVoiceEnrols() throws {
        let root = try TempRoot()
        let (store, directory, m) = try VoiceSaveTagsTests.meeting(root)
        let transcript = try #require(try store.loadTranscript(id: m.id))
        let lineVoices = LineVoices(transcript: transcript, voices: try store.loadVoices(id: m.id))
        var a = SpeakerAssignments()
        try a.assign(voice: Self.second, to: "p-00000002", lineVoices: lineVoices, in: transcript)
        #expect(try directory.saveAssignments(a, meetingID: m.id, enrolVoices: true).isEmpty)
        let sam = try #require(try PersonaStore(root: root.url).load().persona("p-00000002"))
        let fresh = sam.voiceSamples.filter { $0.meetingID == m.id }
        #expect(fresh.count == 1)
        #expect(fresh[0].embedding == (try VoiceClusters.mean([VoiceFixtures.turns[1].embedding,
                                                               VoiceFixtures.turns[3].embedding])))
    }
}
