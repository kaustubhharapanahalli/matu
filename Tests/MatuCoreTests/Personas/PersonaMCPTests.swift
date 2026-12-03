import Foundation
import Testing
@testable import MatuCore

@Suite("Personas: MCP")
struct PersonaMCPTests {
    static let id = "2026-11-30_140000_abcd"

    /// The MCP fixture folder with Me renamed to "Kaus" and Others tagged Priya.
    static func taggedServer(_ tmp: TempRoot) throws -> (MCPServer, MeetingStore) {
        let root = try MCPFixtures.copyMeetings(into: tmp)
        let store = MeetingStore(root: root)
        var book = try PersonaFixtures.book()
        try book.update("me", name: "Kaus", role: nil, notes: nil, now: PersonaFixtures.t0)
        try PersonaStore(root: root).save(book)
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        try store.saveSpeakerAssignments(a, id: id)
        return (MCPServer(store: store, timeZone: MCPFixtures.utc), store)
    }

    @Test func getMeetingListsSpeakersWhenTagged() throws {
        let tmp = try TempRoot()
        let (server, _) = try Self.taggedServer(tmp)
        let r = try server.callTool("get_meeting", #"{"id":"\#(Self.id)","include":[]}"#)
        let speakers = try #require(r.structured?["meeting"]?["speakers"]?.arrayValue)
        #expect(speakers.contains(.object(["name": .string("Priya Raman"), "role": .string("advisor"),
                                           "personaId": .string("p-00000001")])))
        #expect(speakers.contains(.object(["name": .string("Kaus"), "personaId": .string("me")])))
    }

    @Test func untaggedMeetingHasNoSpeakersKey() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"\#(Self.id)","include":[]}"#)
        #expect(r.structured?["meeting"]?["speakers"] == nil)
    }

    @Test func searchHitsCarryPersonaNames() throws {
        let tmp = try TempRoot()
        let (server, _) = try Self.taggedServer(tmp)
        let hits = try #require(try server.callTool("search_meetings", #"{"query":"gpu budget"}"#).structured?["hits"]?.arrayValue)
        #expect(hits[0]["speaker"] == .string("Me"))        // the track, unchanged
        #expect(hits[0]["speakerName"] == .string("Kaus"))
        #expect(hits[1]["speakerName"] == nil)              // summary hit
        let plainRoot = try TempRoot()
        let plain = try #require(try MCPFixtures.server(plainRoot)
            .callTool("search_meetings", #"{"query":"gpu budget"}"#).structured?["hits"]?.arrayValue)
        #expect(plain[0]["speakerName"] == nil)
    }

    @Test func guardUnreadableSpeakersFileIsReportedNotFatal() throws {
        let tmp = try TempRoot()
        let (server, store) = try Self.taggedServer(tmp)
        try Data(#"{"schemaVersion":7}"#.utf8).write(to: try store.url(for: .speakersJSON, meetingID: Self.id))
        let r = try server.callTool("get_meeting", #"{"id":"\#(Self.id)","include":[]}"#)
        #expect(r["result"]?["isError"] == .bool(false))
        #expect(r.structured?["meeting"]?["speakers"] == nil)
        #expect(r.structured?["meeting"]?["speakersProblem"]?.stringValue?.contains("schemaVersion 7") == true)
    }

    @Test("An untagged group meeting with voices.json names its Others lines by voice; a broken voices.json costs only those names")
    func voiceNamesWithoutTags() throws {
        let tmp = try TempRoot()
        let root = try MCPFixtures.copyMeetings(into: tmp)
        let store = MeetingStore(root: root)
        // Two attendees, so the Others track has no single person's name.
        var meeting = try store.load(id: Self.id)
        meeting.attendees = ["Priya Raman", "Sam Lee"]
        try store.save(meeting)
        try store.saveVoices(MeetingVoices(model: VoiceFixtures.model,
                                           tracks: [TrackVoices(track: .others, turns: [VoiceFixtures.turn(6, 15, 0)])],
                                           failures: []), id: Self.id)
        let server = MCPServer(store: store, timeZone: MCPFixtures.utc)
        let hits = try #require(try server.callTool("search_meetings", #"{"query":"spectral gating"}"#)
            .structured?["hits"]?.arrayValue)
        #expect(hits.first?["speaker"] == .string("Others"))
        #expect(hits.first?["speakerName"] == .string("Voice 1"))

        try Data("{ broken".utf8).write(to: try store.url(for: .voicesJSON, meetingID: Self.id))
        let r = try server.callTool("search_meetings", #"{"query":"spectral gating"}"#)
        #expect(r["result"]?["isError"] == .bool(false))
        #expect(r.structured?["hits"]?.arrayValue?.first?["speakerName"] == nil)
    }

    @Test func determinism() throws {
        let rootA = try TempRoot(), rootB = try TempRoot()
        let a = try Self.taggedServer(rootA).0.callTool("get_meeting", #"{"id":"\#(Self.id)"}"#)
        let b = try Self.taggedServer(rootB).0.callTool("get_meeting", #"{"id":"\#(Self.id)"}"#)
        #expect(a.structured?["meeting"]?["speakers"] != nil)
        #expect(a == b)
    }
}
