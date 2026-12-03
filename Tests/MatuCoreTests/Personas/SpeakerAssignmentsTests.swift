import Foundation
import Testing
@testable import MatuCore

extension PersonaFixtures {
    /// Four lines: others, me, others, others.
    static let transcript: [TranscriptSegment] = [
        TranscriptSegment(start: 0, end: 4, speaker: .others, text: "Hi, shall we start?"),
        TranscriptSegment(start: 5, end: 9, speaker: .me, text: "Sure. Baselines are done."),
        TranscriptSegment(start: 10, end: 14, speaker: .others, text: "Sam, can you add the ablation?"),
        TranscriptSegment(start: 15, end: 19, speaker: .others, text: "Yes, I will run it tonight."),
    ]
}

@Suite("SpeakerAssignments")
struct SpeakerAssignmentsTests {
    let t = PersonaFixtures.transcript

    @Test func emptyByDefault() {
        let a = SpeakerAssignments()
        #expect(a.isEmpty)
        #expect(a.personaID(forLine: 0) == nil)
    }

    @Test func trackAndLineAssignments() throws {
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        try a.assign(lines: [3, 2], to: "p-00000002", in: t)
        #expect(!a.isEmpty)
        #expect(a.tracks == [.others: "p-00000001"])
        #expect(a.lines == [LineAssignment(index: 2, start: 10, personaID: "p-00000002"),
                            LineAssignment(index: 3, start: 15, personaID: "p-00000002")])
        #expect(a.personaID(forLine: 3) == "p-00000002")
        #expect(a.personaIDs == ["p-00000001", "p-00000002"])
        // Re-tagging a line replaces it; nil clears it; nil track clears it.
        try a.assign(lines: [3], to: "p-00000001", in: t)
        try a.assign(lines: [2], to: nil, in: t)
        a.assignTrack(.others, to: nil)
        #expect(a.lines == [LineAssignment(index: 3, start: 15, personaID: "p-00000001")])
        #expect(a.tracks.isEmpty)
    }

    @Test func guardLineOverrideOutsideTranscript() throws {
        var a = SpeakerAssignments()
        #expect(throws: PersonaError.lineOutOfRange(index: 4, count: 4)) {
            try a.assign(lines: [1, 4], to: "p-1", in: t)
        }
        #expect(throws: PersonaError.lineOutOfRange(index: -1, count: 4)) {
            try a.assign(lines: [-1], to: "p-1", in: t)
        }
        #expect(a.isEmpty)   // nothing half-applied
    }

    @Test func replaceAndDetachPersona() throws {
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-1")
        try a.assign(lines: [1, 2], to: "p-2", in: t)
        a.replacePersona("p-2", with: "p-1")
        #expect(a.personaIDs == ["p-1"])
        a.replacePersona("p-1", with: nil)
        #expect(a.isEmpty)
    }

    @Test func dropsLinesTaggedOnAnEarlierTranscript() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [1, 3], to: "p-1", in: t)
        let shorter = Array(t.prefix(2))
        var moved = t
        moved[1].start = 6
        #expect(a.droppingStaleLines(for: shorter).lines.map(\.index) == [1])
        #expect(a.droppingStaleLines(for: moved).lines.map(\.index) == [3])
    }

    @Test func storeRoundTripAndOldMeetingsLoad() throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = StoreFixtures.meeting()
        try store.create(m)
        #expect(try store.loadSpeakerAssignments(id: m.id) == nil)   // old meeting: no file
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-1")
        try a.assign(lines: [2], to: "p-2", in: t)
        try store.saveSpeakerAssignments(a, id: m.id)
        #expect(try store.loadSpeakerAssignments(id: m.id) == a)
    }

    @Test func determinismAndReadableFormat() throws {
        var a = SpeakerAssignments()
        a.assignTrack(.room, to: "p-3")
        a.assignTrack(.others, to: "p-1")
        try a.assign(lines: [2], to: "p-2", in: t)
        let d1 = try SpeakerAssignments.encode(a), d2 = try SpeakerAssignments.encode(a)
        #expect(d1 == d2)
        let text = String(decoding: d1, as: UTF8.self)
        #expect(text == """
        {
          "lines" : [
            {
              "index" : 2,
              "personaID" : "p-2",
              "start" : 10
            }
          ],
          "schemaVersion" : 1,
          "tracks" : {
            "others" : "p-1",
            "room" : "p-3"
          }
        }
        """)
    }

    @Test(arguments: [
        "[]",
        #"{"schemaVersion":1,"tracks":{"guest":"p-1"}}"#,                       // unknown track
        #"{"schemaVersion":1,"lines":[{"index":"one","start":0,"personaID":"p"}]}"#,
        #"{"schemaVersion":1,"lines":[{"index":1,"start":0,"personaID":"a"},{"index":1,"start":0,"personaID":"b"}]}"#,
    ])
    func guardCorruptSpeakersFile(_ json: String) throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = StoreFixtures.meeting()
        let folder = try store.create(m)
        try Data(json.utf8).write(to: folder.appendingPathComponent("speakers.json"))
        #expect {
            try store.loadSpeakerAssignments(id: m.id)
        } throws: { error in
            if case StoreError.corrupt(_, .speakersJSON, _) = error { return true }
            return false
        }
    }

    @Test func guardNewerSpeakersSchema() throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = StoreFixtures.meeting()
        let folder = try store.create(m)
        try Data(#"{"schemaVersion":3,"tracks":[]}"#.utf8).write(to: folder.appendingPathComponent("speakers.json"))
        #expect(throws: PersonaError.unsupportedSchemaVersion(file: "speakers.json", found: 3, supported: 1)) {
            try store.loadSpeakerAssignments(id: m.id)
        }
    }

    @Test func tolerantMissingKeys() throws {
        let a = try SpeakerAssignments.decode(Data(#"{"schemaVersion":1,"x":1}"#.utf8))
        #expect(a.isEmpty)
    }
}
