import Foundation
import Testing
@testable import MatuCore

/// Unit tests for the "Meeting store" block.
@Suite("MeetingStore")
struct MeetingStoreTests {
    // MARK: Layout

    @Test("File names match the documented folder format")
    func fileNames() {
        let names = MeetingFile.allCases.map(\.fileName)
        #expect(names == [
            "meeting.json", "mic.caf", "system.caf", "notes.md", "notes.json",
            "transcript.json", "transcript.md", "summary.json", "summary.md",
            "speakers.json", "voices.json",
        ])
    }

    @Test("url(for:meetingID:) is <root>/<id>/<file>")
    func urlLayout() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let url = try store.url(for: .transcriptJSON, meetingID: "2026-11-30_140000_abcd")
        #expect(url.path == tmp.url.appendingPathComponent("2026-11-30_140000_abcd/transcript.json").path)
    }

    // MARK: Create, save, load

    @Test("create makes the folder and meeting.json; load returns the same meeting")
    func createThenLoad() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let meeting = StoreFixtures.meeting()
        let folder = try store.create(meeting)
        #expect(folder.lastPathComponent == meeting.id)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("meeting.json").path))
        #expect(try store.load(id: meeting.id) == meeting)
    }

    @Test("create makes the root when it does not exist yet")
    func createMakesRoot() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url.appendingPathComponent("Meetings"))
        _ = try store.create(StoreFixtures.meeting())
        #expect(try store.list().meetings.count == 1)
    }

    @Test("save overwrites meeting.json")
    func saveOverwrites() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        var meeting = StoreFixtures.meeting()
        _ = try store.create(meeting)
        meeting.title = "Renamed"
        meeting.status = .failed
        meeting.errorMessage = "server unreachable"
        try store.save(meeting)
        #expect(try store.load(id: meeting.id) == meeting)
    }

    @Test("meeting.json is pretty-printed, sorted, ISO-8601 UTC, with schemaVersion 1")
    func meetingJSONFormat() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let meeting = StoreFixtures.meeting()
        _ = try store.create(meeting)
        let text = try String(contentsOf: store.url(for: .meetingJSON, meetingID: meeting.id), encoding: .utf8)
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(text.contains("\"createdAt\" : \"2026-11-30T00:53:20.000Z\""))
        #expect(text.contains("\n  \"id\" : \"2026-11-30_140000_abcd\""))
        let object = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(object["schemaVersion"] as? Int == 1)
        // Sorted keys: "createdAt" comes before "duration" comes before "schemaVersion".
        let c = try #require(text.range(of: "\"createdAt\""))
        let d = try #require(text.range(of: "\"duration\""))
        let s = try #require(text.range(of: "\"schemaVersion\""))
        #expect(c.lowerBound < d.lowerBound && d.lowerBound < s.lowerBound)
    }

    @Test("Dates keep millisecond precision and are stable across load-save cycles")
    func millisecondDates() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        var meeting = StoreFixtures.meeting()
        meeting.createdAt = Date(timeIntervalSince1970: 1_796_000_000.1234)
        _ = try store.create(meeting)
        let fileURL = try store.url(for: .meetingJSON, meetingID: meeting.id)
        let first = try Data(contentsOf: fileURL)
        #expect(String(decoding: first, as: UTF8.self).contains("00:53:20.123Z"))
        for _ in 0..<3 { try store.save(try store.load(id: meeting.id)) }
        #expect(try Data(contentsOf: fileURL) == first)
    }

    @Test("Date text is a fixed point of format → parse → format across 20,000 millisecond values")
    func dateFormatIsStable() throws {
        for i in 0..<20_000 {
            let date = Date(timeIntervalSince1970: 1_796_000_000 + Double(i) * 0.001 + 0.0004)
            let text = StoreCoding.formatDate(date)
            let parsed = try #require(StoreCoding.parseDate(text))
            if StoreCoding.formatDate(parsed) != text {
                Issue.record("\(text) re-formats as \(StoreCoding.formatDate(parsed))"); return
            }
        }
        // A whole-millisecond instant formats to exactly that millisecond.
        #expect(StoreCoding.formatDate(Date(timeIntervalSince1970: 1_796_000_000.123)) == "2026-11-30T00:53:20.123Z")
        // Dates before 1970 and inputs without fractions or with offsets parse too.
        #expect(StoreCoding.formatDate(Date(timeIntervalSince1970: -0.25)) == "1969-12-31T23:59:59.750Z")
        #expect(StoreCoding.parseDate("2026-11-30T00:53:20Z") == StoreFixtures.baseDate)
        #expect(StoreCoding.parseDate("2026-11-30T01:53:20.5+01:00") == StoreFixtures.baseDate.addingTimeInterval(0.5))
        #expect(StoreCoding.parseDate("yesterday") == nil)
    }

    @Test("meeting.json without schemaVersion loads as version 1")
    func missingSchemaVersionIsOne() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let meeting = StoreFixtures.meeting()
        _ = try store.create(meeting)
        let json = """
        {"createdAt":"2026-11-30T00:53:20Z","duration":2880,"id":"2026-11-30_140000_abcd",
         "mode":"call","status":"ready","summaryModel":"test-model","tags":["advisor"],"title":"Advisor sync"}
        """
        try Data(json.utf8).write(to: store.url(for: .meetingJSON, meetingID: meeting.id))
        #expect(try store.load(id: meeting.id) == meeting)
    }

    // MARK: Determinism

    @Test("Determinism: two saves of the same meeting give identical meeting.json bytes")
    func saveIsDeterministic() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let meeting = StoreFixtures.meeting()
        _ = try store.create(meeting)
        let fileURL = try store.url(for: .meetingJSON, meetingID: meeting.id)
        let a = try Data(contentsOf: fileURL)
        try store.save(meeting)
        let b = try Data(contentsOf: fileURL)
        #expect(a == b)
        // A second store on a different root writes the same bytes too.
        let other = try TempRoot()
        let store2 = MeetingStore(root: other.url)
        _ = try store2.create(meeting)
        #expect(try Data(contentsOf: store2.url(for: .meetingJSON, meetingID: meeting.id)) == a)
    }

    // MARK: Listing

    @Test("list returns meetings newest first, ties broken by id descending")
    func listOrder() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        _ = try store.create(StoreFixtures.meeting(id: "a_old", offset: -3600))
        _ = try store.create(StoreFixtures.meeting(id: "b_new", offset: 3600))
        _ = try store.create(StoreFixtures.meeting(id: "c_tie", offset: 0))
        _ = try store.create(StoreFixtures.meeting(id: "d_tie", offset: 0))
        let listing = try store.list()
        #expect(listing.meetings.map(\.id) == ["b_new", "d_tie", "c_tie", "a_old"])
        #expect(listing.problems.isEmpty)
    }

    @Test("list of a root that does not exist yet is empty, not an error")
    func listMissingRoot() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url.appendingPathComponent("nope"))
        let listing = try store.list()
        #expect(listing.meetings.isEmpty && listing.problems.isEmpty)
    }

    @Test("list ignores hidden entries and plain files in the root")
    func listIgnoresHiddenAndFiles() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        _ = try store.create(StoreFixtures.meeting())
        try Data().write(to: tmp.url.appendingPathComponent(".DS_Store"))
        try Data().write(to: tmp.url.appendingPathComponent("README.txt"))
        try FileManager.default.createDirectory(at: tmp.url.appendingPathComponent(".git"),
                                                withIntermediateDirectories: false)
        let listing = try store.list()
        #expect(listing.meetings.count == 1)
        #expect(listing.problems.isEmpty)
    }

    // MARK: Transcript, notes, summary

    @Test("Transcript round-trips; absent transcript loads as nil")
    func transcriptRoundTrip() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        #expect(try store.loadTranscript(id: m.id) == nil)
        let segments = [
            TranscriptSegment(start: 0, end: 2.5, speaker: .me, text: "Hello"),
            TranscriptSegment(start: 2.5, end: 4, speaker: .others, text: "Hi there"),
        ]
        try store.saveTranscript(segments, id: m.id)
        #expect(try store.loadTranscript(id: m.id) == segments)
    }

    @Test("Notes write notes.json and notes.md; absent notes load as nil")
    func notesRoundTrip() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        #expect(try store.loadNotes(id: m.id) == nil)
        let lines = [NoteLine(text: "Budget", time: 12), NoteLine(text: "", time: 30, isMark: true)]
        try store.saveNotes(lines, markdown: "- Budget\n", id: m.id)
        #expect(try store.loadNotes(id: m.id) == lines)
        let md = try String(contentsOf: store.url(for: .notesMarkdown, meetingID: m.id), encoding: .utf8)
        #expect(md == "- Budget\n")
    }

    @Test("Summary writes summary.json and summary.md; absent summary loads as nil")
    func summaryRoundTrip() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        #expect(try store.loadSummary(id: m.id) == nil)
        let summary = Summary(
            templateID: "general", overview: "We met.",
            sections: [SummarySection(title: "Action items",
                                      items: [SummaryItem(text: "Send deck", time: 61, owner: "Priya")])],
            filledNotes: [], model: "test-model")
        try store.saveSummary(summary, markdown: "# Summary\n", id: m.id)
        #expect(try store.loadSummary(id: m.id) == summary)
        let md = try String(contentsOf: store.url(for: .summaryMarkdown, meetingID: m.id), encoding: .utf8)
        #expect(md == "# Summary\n")
    }

    @Test("writeText writes a Markdown file")
    func writeTextMarkdown() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        try store.writeText("Me: Hello\n", to: .transcriptMarkdown, id: m.id)
        let text = try String(contentsOf: store.url(for: .transcriptMarkdown, meetingID: m.id), encoding: .utf8)
        #expect(text == "Me: Hello\n")
    }

    // MARK: Trash

    @Test("moveToTrash moves the folder to the trash")
    func trashMovesFolder() throws {
        let tmp = try TempRoot()
        let root = tmp.url.appendingPathComponent("Meetings")
        let trash = FolderTrash(folder: tmp.url.appendingPathComponent("Trash"))
        let store = MeetingStore(root: root, trash: trash)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        try store.moveToTrash(id: m.id)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(m.id).path))
        #expect(FileManager.default.fileExists(atPath: trash.folder.appendingPathComponent("\(m.id)/meeting.json").path))
        #expect(throws: StoreError.notFound(id: m.id)) { try store.load(id: m.id) }
    }

    // MARK: Guards

    @Test("Guard: ids that could escape the root are rejected",
          arguments: ["../evil", "a/b", "..", ".", "", ".hidden", "a\0b", "/abs"])
    func invalidIDsRejected(id: String) throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        #expect(throws: StoreError.invalidID(id)) { _ = try store.create(StoreFixtures.meeting(id: id)) }
        #expect(throws: StoreError.invalidID(id)) { _ = try store.load(id: id) }
        #expect(throws: StoreError.invalidID(id)) { _ = try store.url(for: .meetingJSON, meetingID: id) }
        #expect(throws: StoreError.invalidID(id)) { try store.writeText("x", to: .notesMarkdown, id: id) }
        #expect(throws: StoreError.invalidID(id)) { try store.moveToTrash(id: id) }
        // Nothing was written anywhere next to the root.
        let siblings = try FileManager.default.contentsOfDirectory(atPath: tmp.url.path)
        #expect(siblings.isEmpty)
    }

    @Test("Guard: create on an existing id throws and leaves the old meeting untouched")
    func createExistingThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        var other = m
        other.title = "Impostor"
        #expect(throws: StoreError.alreadyExists(id: m.id)) { _ = try store.create(other) }
        #expect(try store.load(id: m.id).title == "Advisor sync")
    }

    @Test("Guard: load of a missing id throws notFound")
    func loadMissingThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        #expect(throws: StoreError.notFound(id: "missing")) { _ = try store.load(id: "missing") }
        #expect(throws: StoreError.notFound(id: "missing")) { _ = try store.loadTranscript(id: "missing") }
        #expect(throws: StoreError.notFound(id: "missing")) { _ = try store.loadSummary(id: "missing") }
    }

    @Test("Guard: save and other writes to a meeting that was never created throw notFound")
    func saveMissingThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting(id: "ghost")
        #expect(throws: StoreError.notFound(id: "ghost")) { try store.save(m) }
        #expect(throws: StoreError.notFound(id: "ghost")) { try store.saveTranscript([], id: "ghost") }
        #expect(throws: StoreError.notFound(id: "ghost")) { try store.writeText("x", to: .notesMarkdown, id: "ghost") }
        #expect(!FileManager.default.fileExists(atPath: tmp.url.appendingPathComponent("ghost").path))
    }

    @Test("Guard: meeting.json with a newer schemaVersion throws, naming both versions")
    func newerSchemaThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        let url = try store.url(for: .meetingJSON, meetingID: m.id)
        var text = try String(contentsOf: url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 2")
        try Data(text.utf8).write(to: url)
        #expect(throws: StoreError.unsupportedSchemaVersion(id: m.id, found: 2, supported: 1)) {
            _ = try store.load(id: m.id)
        }
        let error = StoreError.unsupportedSchemaVersion(id: m.id, found: 2, supported: 1)
        #expect(error.description.contains("2") && error.description.contains("newer"))
    }

    @Test("Guard: corrupt meeting.json throws corrupt, naming the file")
    func corruptMeetingThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        try Data("{ not json".utf8).write(to: store.url(for: .meetingJSON, meetingID: m.id))
        #expect {
            _ = try store.load(id: m.id)
        } throws: { error in
            guard case StoreError.corrupt(let id, let file, _) = error else { return false }
            return id == m.id && file == .meetingJSON
        }
    }

    @Test("Guard: meeting.json whose id differs from its folder name throws idMismatch")
    func idMismatchThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        _ = try store.create(StoreFixtures.meeting(id: "real"))
        try FileManager.default.copyItem(at: tmp.url.appendingPathComponent("real"),
                                         to: tmp.url.appendingPathComponent("copy"))
        #expect(throws: StoreError.idMismatch(folder: "copy", file: "real")) { _ = try store.load(id: "copy") }
    }

    @Test("Guard: list reports unreadable meetings instead of hiding them")
    func listReportsProblems() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        _ = try store.create(StoreFixtures.meeting(id: "good"))
        _ = try store.create(StoreFixtures.meeting(id: "broken"))
        try Data("garbage".utf8).write(to: store.url(for: .meetingJSON, meetingID: "broken"))
        try FileManager.default.createDirectory(at: tmp.url.appendingPathComponent("empty"),
                                                withIntermediateDirectories: false)
        let listing = try store.list()
        #expect(listing.meetings.map(\.id) == ["good"])
        #expect(listing.problems.map(\.folderName) == ["broken", "empty"])
        guard case .corrupt = listing.problems[0].error else {
            Issue.record("expected corrupt, got \(listing.problems[0].error)"); return
        }
        #expect(listing.problems[1].error == .notFound(id: "empty"))
    }

    @Test("Guard: list on a root that is a file throws rootNotDirectory")
    func listRootIsFile() throws {
        let tmp = try TempRoot()
        let file = tmp.url.appendingPathComponent("Meetings")
        try Data().write(to: file)
        let store = MeetingStore(root: file)
        #expect(throws: StoreError.rootNotDirectory(file.path)) { _ = try store.list() }
    }

    @Test("Guard: a failed write leaves the previous file intact")
    func failedWriteKeepsOldFile() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        var m = StoreFixtures.meeting()
        let folder = try store.create(m)
        try store.saveTranscript([TranscriptSegment(start: 0, end: 1, speaker: .me, text: "old")], id: m.id)
        let meetingBefore = try Data(contentsOf: store.url(for: .meetingJSON, meetingID: m.id))
        let transcriptBefore = try Data(contentsOf: store.url(for: .transcriptJSON, meetingID: m.id))

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        m.title = "Changed"
        #expect { try store.save(m) } throws: { error in
            guard case StoreError.writeFailed(let id, let file, _) = error else { return false }
            return id == m.id && file == .meetingJSON
        }
        #expect(throws: StoreError.self) {
            try store.saveTranscript([TranscriptSegment(start: 0, end: 1, speaker: .me, text: "new")], id: m.id)
        }
        #expect(try Data(contentsOf: store.url(for: .meetingJSON, meetingID: m.id)) == meetingBefore)
        #expect(try Data(contentsOf: store.url(for: .transcriptJSON, meetingID: m.id)) == transcriptBefore)
        // No temporary files were left behind in the folder.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names == ["meeting.json", "transcript.json"])
    }

    @Test("Guard: writeText refuses non-Markdown files")
    func writeTextRefusesStructuredFiles() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        for file in [MeetingFile.meetingJSON, .transcriptJSON, .notesJSON, .summaryJSON, .micAudio, .systemAudio] {
            #expect(throws: StoreError.notTextFile(file)) { try store.writeText("x", to: file, id: m.id) }
        }
        #expect(try store.load(id: m.id) == m)
    }

    @Test("Guard: when the trash is unavailable, moveToTrash throws and deletes nothing")
    func trashUnavailableKeepsFolder() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url, trash: UnavailableTrash())
        let m = StoreFixtures.meeting()
        _ = try store.create(m)
        #expect { try store.moveToTrash(id: m.id) } throws: { error in
            guard case StoreError.trashUnavailable(let id, _) = error else { return false }
            return id == m.id
        }
        #expect(try store.load(id: m.id) == m)
    }

    @Test("Guard: moveToTrash of a missing id throws notFound")
    func trashMissingThrows() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url, trash: UnavailableTrash())
        #expect(throws: StoreError.notFound(id: "nope")) { try store.moveToTrash(id: "nope") }
    }

    @Test("Real Finder trash (touches ~/.Trash)",
          .enabled(if: ProcessInfo.processInfo.environment["MATU_LIVE"] == "1", "needs the user's Trash"))
    func realTrash() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        let m = StoreFixtures.meeting(id: "matu-live-trash-test-\(UUID().uuidString.prefix(6))")
        _ = try store.create(m)
        try store.moveToTrash(id: m.id)
        #expect(throws: StoreError.notFound(id: m.id)) { _ = try store.load(id: m.id) }
    }
}
