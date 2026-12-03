import Foundation
import Testing
@testable import MatuCore

@Suite("Transcript presentation")
struct TranscriptPresentationTests {
    let segs = [TranscriptSegment(start: 0, end: 4, speaker: .me, text: "Hello there"),
                TranscriptSegment(start: 5, end: 9, speaker: .others, text: "Café budget"),
                TranscriptSegment(start: 10, end: 12, speaker: .me, text: "Next")]

    @Test("Speaker names: labels, one-to-one name, then renames")
    func names() {
        let call = P.meeting(attendees: ["Sam"])
        #expect(TranscriptPresentation.speakerNames(call, renames: [:], nameOtherPerson: false)[.others] == "Others")
        #expect(TranscriptPresentation.speakerNames(call, renames: [:], nameOtherPerson: true)[.others] == "Sam")
        #expect(TranscriptPresentation.speakerNames(call, renames: [.others: "Prof. K"], nameOtherPerson: true)[.others] == "Prof. K")
        let group = P.meeting(attendees: ["A", "B"])
        #expect(TranscriptPresentation.speakerNames(group, renames: [:], nameOtherPerson: true)[.others] == "Others")
        let room = P.meeting(mode: .inPerson, attendees: ["Sam"])
        #expect(TranscriptPresentation.speakerNames(room, renames: [:], nameOtherPerson: true)[.others] == "Others")
    }

    @Test("Guard: a blank rename is ignored")
    func blankRename() {
        #expect(TranscriptPresentation.speakerNames(P.meeting(), renames: [.me: "  "], nameOtherPerson: false)[.me] == "Me")
    }

    @Test("Rows interleave Marks by time, Marks first on a tie")
    func rows() {
        let notes = [NoteLine(text: "", time: 5, isMark: true), NoteLine(text: "line", time: 2, isMark: false),
                     NoteLine(text: "untimed", time: nil, isMark: true)]
        let names = TranscriptPresentation.speakerNames(P.meeting(), renames: [:], nameOtherPerson: false)
        let r = TranscriptPresentation.rows(segments: segs, notes: notes, names: names)
        #expect(r.map(\.time) == [0, 5, 5, 10])
        #expect(r[1] == .mark(time: 5, text: ""))
        #expect(r[2] == .segment(index: 1, segment: segs[1], speakerName: "Others"))
    }

    @Test("Find filters by text or speaker, ignoring case and accents")
    func find() {
        let names = TranscriptPresentation.speakerNames(P.meeting(), renames: [:], nameOtherPerson: false)
        #expect(TranscriptPresentation.rows(segments: segs, notes: [], names: names, query: "cafe").count == 1)
        #expect(TranscriptPresentation.rows(segments: segs, notes: [], names: names, query: "ME").count == 2)
        #expect(TranscriptPresentation.rows(segments: segs, notes: [], names: names, query: "  ").count == 3)
    }

    @Test("Segment at a time")
    func segmentAt() {
        #expect(TranscriptPresentation.segmentIndex(at: 6, in: segs) == 1)
        #expect(TranscriptPresentation.segmentIndex(at: 100, in: segs) == 2)
        #expect(TranscriptPresentation.segmentIndex(at: 0, in: segs) == 0)
    }

    @Test("Guard: before the first segment or with no transcript there is no current segment")
    func noSegment() {
        #expect(TranscriptPresentation.segmentIndex(at: -1, in: segs) == nil)
        #expect(TranscriptPresentation.segmentIndex(at: 3, in: []) == nil)
    }

    @Test("Player labels and speeds")
    func player() {
        #expect(TranscriptPresentation.playerLabel(position: 724, duration: 2892) == "12:04 / 48:12")
        #expect(TranscriptPresentation.speeds.map(TranscriptPresentation.speedLabel) == ["1×", "1.25×", "1.5×", "2×"])
        #expect(TranscriptPresentation.nextSpeed(after: 2) == 1)
        #expect(TranscriptPresentation.nextSpeed(after: 1.25) == 1.5)
        #expect(TranscriptPresentation.nextSpeed(after: 3) == 1)
        #expect(PlaybackTrack.me.volumes == (1, 0) && PlaybackTrack.others.volumes == (0, 1))
        #expect(TranscriptPresentation.markLabel(time: 1421, text: "") == "Marker · 23:41")
    }

    @Test("Determinism")
    func determinism() {
        let names = TranscriptPresentation.speakerNames(P.meeting(), renames: [:], nameOtherPerson: false)
        let notes = (0..<5).map { NoteLine(text: "\($0)", time: Double($0 * 3), isMark: true) }
        #expect(TranscriptPresentation.rows(segments: segs, notes: notes, names: names)
            == TranscriptPresentation.rows(segments: segs, notes: notes, names: names))
    }
}

@Suite("Local state and templates")
struct LocalStateTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("matu-state-\(UUID().uuidString)/app-state.json")
    }

    @Test("A missing file gives empty state; save then load round-trips")
    func roundTrip() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = LocalStateStore(fileURL: url)
        #expect(try store.load() == LocalState())
        let s = LocalState(doneActions: ["m1": ["a"]], speakerNames: ["m1": ["others": "Sam", "bogus": "x"]],
                           customTemplates: [SummaryTemplate(id: "mine", name: "Mine", sections: ["A"])])
        try store.save(s)
        let back = try store.load()
        #expect(back == s)
        #expect(back.renames(for: "m1") == [.others: "Sam"])
        #expect(back.renames(for: "none").isEmpty)
    }

    @Test("Guard: a corrupt file throws and is left untouched", arguments: ["not json", "{\"x\":1}", "{\"schemaVersion\":1}"])
    func corrupt(contents: String) throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        #expect { try LocalStateStore(fileURL: url).load() } throws: { e in
            if case .corrupt = e as? LocalStateError { return true }
            return false
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == contents)
    }

    @Test("Guard: a newer schema version is refused")
    func newer() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":99}"#.utf8).write(to: url)
        #expect(throws: LocalStateError.unsupportedSchemaVersion(99)) { try LocalStateStore(fileURL: url).load() }
    }

    @Test("Guard: an unwritable location reports writeFailed")
    func writeFailed() {
        let store = LocalStateStore(fileURL: URL(fileURLWithPath: "/dev/null/x/app-state.json"))
        #expect { try store.save(LocalState()) } throws: { e in
            if case .writeFailed = e as? LocalStateError { return true }
            return false
        }
    }

    @Test("Catalog: edited built-ins replace in place, new ones follow")
    func catalog() {
        let edited = SummaryTemplate(id: "standup", name: "Stand-up (mine)", sections: ["Done"])
        let mine = SummaryTemplate(id: "reading-group", name: "Reading group", sections: ["Paper"])
        let c = TemplateCatalog(custom: [mine, edited])
        #expect(c.all.map(\.id) == BuiltInTemplates.all.map(\.id) + ["reading-group"])
        #expect(c.template("standup")?.name == "Stand-up (mine)")
        #expect(c.isEdited("standup") && !c.isEdited("general") && !c.isEdited("reading-group"))
    }

    @Test("New IDs are slugs and never collide")
    func ids() {
        let c = TemplateCatalog(custom: [SummaryTemplate(id: "reading-group", name: "R", sections: ["A"])])
        #expect(c.newID(for: "Reading  Group!") == "reading-group-2")
        #expect(c.newID(for: "Lab meeting") == "lab-meeting")
        #expect(c.newID(for: "General") == "general-2")
        #expect(c.newID(for: "!!!") == "template")
    }

    @Test("Guard: each invalid template edit is refused")
    func validation() throws {
        func t(_ name: String, _ s: [String]) -> SummaryTemplate { SummaryTemplate(id: "x", name: name, sections: s) }
        #expect(throws: TemplateEditError.emptyName) { try TemplateCatalog.validated(t(" ", ["A"])) }
        #expect(throws: TemplateEditError.noSections) { try TemplateCatalog.validated(t("N", [])) }
        #expect(throws: TemplateEditError.emptySection(index: 1)) { try TemplateCatalog.validated(t("N", ["A", " "])) }
        #expect(throws: TemplateEditError.duplicateSection("a")) { try TemplateCatalog.validated(t("N", ["A", "a"])) }
        #expect(try TemplateCatalog.validated(t(" N ", [" A "])).sections == ["A"])
    }

    @Test("Determinism")
    func determinism() {
        let c = TemplateCatalog(custom: [])
        #expect(c.all == c.all && c.newID(for: "x y") == c.newID(for: "x y"))
    }
}

/// Functional test: one recording's worth of view logic, end to end on disk.
@Suite("App screens functional")
struct AppScreensFunctionalTests {
    @Test("Notes typed while recording are saved, listed, grouped and shown in the transcript")
    func recordingFlow() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("matu-app-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = MeetingStore(root: root)

        // Start: the state machine allows it, the meeting is created first.
        var phase = try RecorderStateMachine.next(.idle, on: .start)
        let meeting = P.meeting("2026-11-30_140000_abcd", at: P.date(2026, 11, 30, 14), duration: 0, status: .recording)
        try store.create(meeting)
        phase = try RecorderStateMachine.next(phase, on: .started)

        // Typing with debounced saves.
        var pad = NotepadModel()
        var deb = try SaveDebouncer()
        var clock = P.date(2026, 11, 30, 14)
        for (i, text) in ["Budget", "Budget\nHiring"].enumerated() {
            pad.edit(to: text, at: Double(60 * (i + 1)))
            deb.noteEdit(at: clock)
            clock = clock.addingTimeInterval(2)
            if deb.shouldSave(now: clock) {
                try store.saveNotes(pad.lines, markdown: NotesMarkdown.render(pad.lines, title: meeting.title), id: meeting.id)
                deb.didSave()
            }
        }
        pad.addMark(at: 150)
        try store.saveNotes(pad.lines, markdown: NotesMarkdown.render(pad.lines, title: meeting.title), id: meeting.id)

        // Stop: save duration, then processing fails (model server offline) and is recorded.
        phase = try RecorderStateMachine.next(phase, on: .stop)
        phase = try RecorderStateMachine.next(phase, on: .stopped)
        var saved = try store.load(id: meeting.id)
        saved.duration = 48 * 60
        saved.status = .failed
        saved.errorMessage = ErrorMessages.message(for: ChatModelError.serverUnreachable(URL(string: "http://localhost:1234/v1")!)).title
        try store.save(saved)
        phase = try RecorderStateMachine.next(phase, on: .processed)
        #expect(phase == .idle)

        // Library.
        let listing = try store.list()
        #expect(listing.problems.isEmpty)
        let grouper = LibraryGrouper(clock: FixedClock(P.now), timeZone: P.utc)
        let sections = grouper.sections(listing.meetings)
        #expect(sections.map(\.group) == [.today])
        let row = MeetingRowText.subtitle(sections[0].meetings[0], dayLabel: grouper.dayLabel(for: saved.createdAt),
                                          hasTranscript: false, openActions: nil)
        #expect(row == "14:00 · Failed: Model server offline")

        // Notes come back with their times; the Mark is a transcript row.
        let notes = try #require(try store.loadNotes(id: meeting.id))
        #expect(notes == [NoteLine(text: "Budget", time: 60, isMark: false),
                          NoteLine(text: "Hiring", time: 120, isMark: false),
                          NoteLine(text: "", time: 150, isMark: true)])
        let md = try String(contentsOf: store.url(for: .notesMarkdown, meetingID: meeting.id), encoding: .utf8)
        #expect(md.contains("- ◆ [02:30] Mark"))
        let rows = TranscriptPresentation.rows(segments: [TranscriptSegment(start: 140, end: 160, speaker: .others, text: "ok")],
                                               notes: notes, names: [:])
        #expect(rows.map(\.time) == [140, 150])
        #expect(rows.last == TranscriptRow.mark(time: 150, text: ""))
    }
}
