import Foundation
import Testing
@testable import MatuCore

/// Each tool's behaviour over the fixture meetings folder.
@Suite("MCP tools")
struct MCPToolsTests {
    // MARK: list_meetings

    @Test("list_meetings lists meetings newest first with id, title, date, duration, mode and status")
    func listNewestFirst() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("list_meetings")
        #expect(r["result"]?["isError"] == .bool(false))
        let meetings = try #require(r.structured?["meetings"]?.arrayValue)
        #expect(meetings.compactMap { $0["id"]?.stringValue } ==
            ["2026-11-30_140000_abcd", "2026-11-28_093000_ef01", "2026-11-20_160000_9a9a"])
        let first = meetings[0]
        #expect(first["title"] == .string("Advisor sync"))
        #expect(first["date"] == .string("2026-11-30T14:00:00Z"))
        #expect(first["duration"] == .string("48:00"))
        #expect(first["durationSeconds"] == .number(2880))
        #expect(first["mode"] == .string("call"))
        #expect(first["status"] == .string("ready"))
        #expect(meetings[1]["errorMessage"]?.stringValue?.contains("did not answer") == true)
    }

    @Test("list_meetings reports unreadable folders as a separate problems list")
    func listProblems() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("list_meetings")
        let problems = try #require(r.structured?["problems"]?.arrayValue)
        #expect(problems.count == 1)
        #expect(problems[0]["folder"] == .string("broken-folder"))
        #expect(problems[0]["reason"]?.stringValue?.hasPrefix("meeting.json of meeting broken-folder could not be read") == true)
    }

    @Test("list_meetings limit keeps the newest; matched counts all")
    func listLimit() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("list_meetings", #"{"limit":1}"#)
        #expect(r.structured?["meetings"]?.arrayValue?.compactMap { $0["id"]?.stringValue } == ["2026-11-30_140000_abcd"])
        #expect(r.structured?["matched"] == .number(3))
    }

    @Test("list_meetings since a date keeps meetings on or after midnight of that day in the server's time zone")
    func listSinceDate() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("list_meetings", #"{"since":"2026-11-28"}"#)
        #expect(r.structured?["meetings"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ==
            ["2026-11-30_140000_abcd", "2026-11-28_093000_ef01"])
    }

    @Test("list_meetings since uses the injected time zone for a bare date")
    func listSinceTimeZone() throws {
        let tmp = try TempRoot()
        // 2026-11-28 midnight in UTC+10 is 2026-11-27T14:00Z; in UTC-10 it is 2026-11-28T10:00Z,
        // after the 09:30Z lab meeting.
        let minus10 = MCPServer(store: MeetingStore(root: try MCPFixtures.copyMeetings(into: tmp)),
                                timeZone: TimeZone(secondsFromGMT: -10 * 3600)!)
        let r = try minus10.callTool("list_meetings", #"{"since":"2026-11-28"}"#)
        #expect(r.structured?["meetings"]?.arrayValue?.compactMap { $0["id"]?.stringValue } == ["2026-11-30_140000_abcd"])
        // Dates come out in that zone too.
        #expect(r.structured?["meetings"]?.arrayValue?.first?["date"] == .string("2026-11-30T04:00:00-10:00"))
    }

    @Test("list_meetings since accepts a date-time with an offset")
    func listSinceDateTime() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("list_meetings", #"{"since":"2026-11-28T09:30:00.000Z"}"#)
        #expect(r.structured?["meetings"]?.arrayValue?.count == 2)
        let tmp2 = try TempRoot()
        let later = try MCPFixtures.server(tmp2).callTool("list_meetings", #"{"since":"2026-11-28T10:30:00+01:00"}"#)
        #expect(later.structured?["meetings"]?.arrayValue?.count == 2)   // 09:30Z is on the boundary
    }

    @Test("list_meetings on a root that does not exist yet lists nothing, not an error")
    func listMissingRoot() throws {
        let tmp = try TempRoot()
        let server = MCPServer(store: MeetingStore(root: tmp.url.appendingPathComponent("nope")), timeZone: MCPFixtures.utc)
        let r = try server.callTool("list_meetings")
        #expect(r["result"]?["isError"] == .bool(false))
        #expect(r.structured?["meetings"] == .array([]))
    }

    @Test("list_meetings on a root that is a file is a tool error with the reason")
    func listRootIsFile() throws {
        let tmp = try TempRoot()
        let file = tmp.url.appendingPathComponent("file")
        try Data("x".utf8).write(to: file)
        let r = try MCPServer(store: MeetingStore(root: file), timeZone: MCPFixtures.utc).callTool("list_meetings")
        #expect(r.isToolError)
        #expect(r.firstText?.contains("is not a folder") == true)
    }

    @Test("Text content is the structured content serialised, so clients without structured content see the same data")
    func textMirrorsStructured() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("list_meetings")
        let text = try #require(r.firstText)
        #expect(try JSONValue.parse(text) == r.structured)
    }

    // MARK: get_meeting

    @Test("get_meeting returns metadata and the text of summary.md, notes.md and transcript.md")
    func getFull() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"2026-11-30_140000_abcd"}"#)
        let s = try #require(r.structured)
        #expect(s["meeting"]?["title"] == .string("Advisor sync"))
        #expect(s["meeting"]?["attendees"] == .array([.string("Priya Raman")]))
        let summaryText = try String(contentsOf: MCPFixtures.meetings
            .appendingPathComponent("2026-11-30_140000_abcd/summary.md"), encoding: .utf8)
        #expect(s["summary"] == .object(["available": .bool(true), "file": .string("summary.md"), "text": .string(summaryText)]))
        #expect(s["notes"]?["text"] == .string("- Ask about the camera-ready deadline\n"))
        #expect(s["transcript"]?["text"]?.stringValue?.contains("**Others** [00:07]") == true)
    }

    @Test("A part with no file says not available, never an empty string")
    func getMissingPart() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"2026-11-28_093000_ef01"}"#)
        let summary = try #require(r.structured?["summary"])
        #expect(summary["available"] == .bool(false))
        #expect(summary["text"] == nil)
        #expect(summary["reason"] == .string("not available: summary.md does not exist"))
        #expect(r.structured?["notes"]?["reason"] == .string("not available: notes.md does not exist"))
        #expect(r.structured?["transcript"]?["available"] == .bool(true))
    }

    @Test("An empty file says not available, never an empty string pretending to be content")
    func getEmptyPart() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"2026-11-20_160000_9a9a","include":["summary"]}"#)
        #expect(r.structured?["summary"] == .object(["available": .bool(false), "file": .string("summary.md"),
                                                    "reason": .string("not available: summary.md is empty")]))
    }

    @Test("A part that is not UTF-8 says why it is not available")
    func getUnreadablePart() throws {
        let tmp = try TempRoot()
        let root = try MCPFixtures.copyMeetings(into: tmp)
        try Data([0xFF, 0xFE, 0x00, 0xC3]).write(to: root.appendingPathComponent("2026-11-20_160000_9a9a/notes.md"))
        let server = MCPServer(store: MeetingStore(root: root), timeZone: MCPFixtures.utc)
        let r = try server.callTool("get_meeting", #"{"id":"2026-11-20_160000_9a9a","include":["notes"]}"#)
        #expect(r.structured?["notes"]?["available"] == .bool(false))
        #expect(r.structured?["notes"]?["reason"] == .string("not available: notes.md is not valid UTF-8 text"))
    }

    @Test("include picks the parts; an empty include gives metadata only")
    func getInclude() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        let onlyNotes = try server.callTool("get_meeting", #"{"id":"2026-11-30_140000_abcd","include":["notes"]}"#)
        #expect(onlyNotes.structured?.objectValue?.keys.sorted() == ["meeting", "notes"])
        let none = try server.callTool("get_meeting", #"{"id":"2026-11-30_140000_abcd","include":[]}"#)
        #expect(none.structured?.objectValue?.keys.sorted() == ["meeting"])
    }

    @Test("An unknown meeting id is a tool error naming the id")
    func getUnknown() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"2020-01-01_000000_zzzz"}"#)
        #expect(r["error"] == nil)
        #expect(r.isToolError)
        #expect(r.firstText == "No meeting with id 2020-01-01_000000_zzzz (missing folder or meeting.json).")
    }

    @Test("An id that tries to leave the meetings folder is a tool error, and nothing outside is read")
    func getPathEscape() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"../../etc"}"#)
        #expect(r.isToolError)
        #expect(r.firstText?.hasPrefix("Invalid meeting id") == true)
    }

    @Test("A corrupt meeting.json is a tool error with the store's reason")
    func getCorrupt() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("get_meeting", #"{"id":"broken-folder"}"#)
        #expect(r.isToolError)
        #expect(r.firstText?.hasPrefix("meeting.json of meeting broken-folder could not be read") == true)
    }

    // MARK: search_meetings

    @Test("search_meetings returns hits with meeting id, title, field, snippet and mm:ss time")
    func searchHits() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("search_meetings", #"{"query":"gpu budget"}"#)
        let hits = try #require(r.structured?["hits"]?.arrayValue)
        // The transcript segment, then the summary overview (untimed first), then the action item.
        #expect(hits.count == 3)
        #expect(hits[0]["meetingId"] == .string("2026-11-30_140000_abcd"))
        #expect(hits[0]["title"] == .string("Advisor sync"))
        #expect(hits[0]["field"] == .string("transcript"))
        #expect(hits[0]["time"] == .string("01:23"))
        #expect(hits[0]["speaker"] == .string("Me"))
        #expect(hits[0]["snippet"] == .string("It did, but the GPU budget for the full sweep is tight."))
        #expect(hits[1]["field"] == .string("summary"))
        #expect(hits[1]["time"] == .null)
        #expect(hits[2]["snippet"] == .string("Request extra GPU budget for the sweep (Priya)"))
        #expect(hits[2]["time"] == .string("01:23"))
    }

    @Test("Untimed hits carry a null time")
    func searchUntimed() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("search_meetings", #"{"query":"lab meeting"}"#)
        let hits = try #require(r.structured?["hits"]?.arrayValue)
        #expect(hits.count == 1)
        #expect(hits[0]["field"] == .string("title"))
        #expect(hits[0]["time"] == .null)
        #expect(hits[0]["speaker"] == nil)
    }

    @Test("search_meetings reports unreadable meetings as problems")
    func searchProblems() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("search_meetings", #"{"query":"cluster"}"#)
        #expect(r.structured?["hits"]?.arrayValue?.count == 1)
        #expect(r.structured?["problems"]?.arrayValue?.first?["folder"] == .string("broken-folder"))
    }

    @Test("search_meetings limit keeps the first hits in search order")
    func searchLimit() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("search_meetings", #"{"query":"gpu","limit":1}"#)
        #expect(r.structured?["hits"]?.arrayValue?.count == 1)
        #expect(r.structured?["hits"]?.arrayValue?.first?["field"] == .string("transcript"))
    }

    @Test("A blank query finds nothing rather than everything")
    func searchBlank() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("search_meetings", #"{"query":"   "}"#)
        #expect(r.structured?["hits"] == .array([]))
    }

    @Test("A root that is a file makes search a tool error")
    func searchRootIsFile() throws {
        let tmp = try TempRoot()
        let file = tmp.url.appendingPathComponent("file")
        try Data("x".utf8).write(to: file)
        let r = try MCPServer(store: MeetingStore(root: file), timeZone: MCPFixtures.utc)
            .callTool("search_meetings", #"{"query":"x"}"#)
        #expect(r.isToolError)
    }
}
