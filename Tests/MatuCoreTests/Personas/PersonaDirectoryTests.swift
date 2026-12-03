import Foundation
import Testing
@testable import MatuCore

@Suite("PersonaDirectory")
struct PersonaDirectoryTests {
    static let utc = TimeZone(identifier: "UTC")!
    let t = PersonaFixtures.transcript

    /// Two meetings tagged with Sam (one by track, one by line), one untagged.
    func setUp(_ root: TempRoot) throws -> (MeetingStore, PersonaDirectory) {
        let store = MeetingStore(root: root.url)
        try PersonaStore(root: root.url).save(try PersonaFixtures.book())
        for (i, id) in ["2026-11-01_100000_aaaa", "2026-11-02_100000_bbbb", "2026-11-03_100000_cccc"].enumerated() {
            try store.create(StoreFixtures.meeting(id: id))
            try store.saveTranscript(t, id: id)
            var a = SpeakerAssignments()
            if i == 0 { a.assignTrack(.others, to: "p-00000002") }
            if i == 1 { a.assignTrack(.others, to: "p-00000001"); try a.assign(lines: [3], to: "p-00000002", in: t) }
            if i < 2 { try store.saveSpeakerAssignments(a, id: id) }
        }
        return (store, PersonaDirectory(store: store, timeZone: Self.utc))
    }

    @Test func referencesListsMeetingsInIDOrder() throws {
        let root = try TempRoot()
        let (_, dir) = try setUp(root)
        let refs = try dir.references(to: "p-00000002")
        #expect(refs.meetingIDs == ["2026-11-01_100000_aaaa", "2026-11-02_100000_bbbb"])
        #expect(refs.unreadableMeetingIDs.isEmpty)
        #expect(try dir.references(to: "p-00000001").meetingIDs == ["2026-11-02_100000_bbbb"])
    }

    @Test func guardDeletingAReferencedPersonaNeedsTheRightCount() throws {
        let root = try TempRoot()
        let (store, dir) = try setUp(root)
        let personasBefore = try Data(contentsOf: PersonaStore(root: root.url).fileURL)
        for wrong in [0, 1, 3] {
            #expect(throws: PersonaError.referenced(id: "p-00000002",
                                                    meetingIDs: ["2026-11-01_100000_aaaa", "2026-11-02_100000_bbbb"],
                                                    confirmed: wrong)) {
                try dir.delete("p-00000002", confirmedMeetingCount: wrong)
            }
        }
        #expect(try Data(contentsOf: PersonaStore(root: root.url).fileURL) == personasBefore)
        #expect(try store.loadSpeakerAssignments(id: "2026-11-01_100000_aaaa")?.tracks == [.others: "p-00000002"])
    }

    @Test func deleteDetachesAndRerendersTranscript() throws {
        let root = try TempRoot()
        let (store, dir) = try setUp(root)
        let book = try dir.delete("p-00000002", confirmedMeetingCount: 2)
        #expect(book.persona("p-00000002") == nil)
        #expect(try PersonaStore(root: root.url).load() == book)
        #expect(try store.loadSpeakerAssignments(id: "2026-11-01_100000_aaaa")?.isEmpty == true)
        #expect(try store.loadSpeakerAssignments(id: "2026-11-02_100000_bbbb") ==
                { var a = SpeakerAssignments(); a.assignTrack(.others, to: "p-00000001"); return a }())
        let md = try PipelineFixtures.text(.transcriptMarkdown, "2026-11-02_100000_bbbb", store)
        // Lines 2 and 3 are now both Priya, so they form one paragraph.
        #expect(md.contains("**[00:10] Priya Raman:** Sam, can you add the ablation? Yes, I will run it tonight."))
        #expect(!md.contains("Sam Lee"))
    }

    @Test func deleteUnreferencedNeedsZero() throws {
        let root = try TempRoot()
        let (_, dir) = try setUp(root)
        var book = try PersonaStore(root: root.url).load()
        try book.add(name: "Ana", now: PersonaFixtures.t0, id: "p-00000003")
        try PersonaStore(root: root.url).save(book)
        #expect(try dir.delete("p-00000003", confirmedMeetingCount: 0).persona("p-00000003") == nil)
    }

    @Test func guardDeleteMeAndUnknown() throws {
        let root = try TempRoot()
        let (_, dir) = try setUp(root)
        #expect(throws: PersonaError.cannotRemoveMe) { try dir.delete("me", confirmedMeetingCount: 0) }
        #expect(throws: PersonaError.unknownPersona(id: "p-x")) { try dir.delete("p-x", confirmedMeetingCount: 0) }
    }

    @Test func guardUnreadableTagsBlockDelete() throws {
        let root = try TempRoot()
        let (store, dir) = try setUp(root)
        try Data("{bad".utf8).write(to: try store.url(for: .speakersJSON, meetingID: "2026-11-03_100000_cccc"))
        #expect(try dir.references(to: "p-00000002").unreadableMeetingIDs == ["2026-11-03_100000_cccc"])
        #expect(throws: PersonaError.unreadableAssignments(meetingIDs: ["2026-11-03_100000_cccc"])) {
            try dir.delete("p-00000002", confirmedMeetingCount: 2)
        }
    }

    @Test func mergeMovesTagsAndRemovesTheSource() throws {
        let root = try TempRoot()
        let (store, dir) = try setUp(root)
        let book = try dir.merge("p-00000002", into: "p-00000001")
        #expect(book.persona("p-00000002") == nil)
        #expect(try store.loadSpeakerAssignments(id: "2026-11-01_100000_aaaa")?.tracks == [.others: "p-00000001"])
        #expect(try store.loadSpeakerAssignments(id: "2026-11-02_100000_bbbb")?.lines.map(\.personaID) == ["p-00000001"])
        #expect(try dir.references(to: "p-00000001").meetingIDs.count == 2)
    }

    @Test func guardMergeIntoSelfOrMergeMe() throws {
        let root = try TempRoot()
        let (_, dir) = try setUp(root)
        #expect(throws: PersonaError.mergeIntoSelf(id: "p-00000001")) { try dir.merge("p-00000001", into: "p-00000001") }
        #expect(throws: PersonaError.cannotRemoveMe) { try dir.merge("me", into: "p-00000001") }
        #expect(throws: PersonaError.unknownPersona(id: "p-x")) { try dir.merge("p-00000001", into: "p-x") }
    }

    @Test func saveAssignmentsValidatesSavesAndRerenders() throws {
        let root = try TempRoot()
        let (store, dir) = try setUp(root)
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        try dir.saveAssignments(a, meetingID: "2026-11-03_100000_cccc")
        #expect(try store.loadSpeakerAssignments(id: "2026-11-03_100000_cccc") == a)
        #expect(try PipelineFixtures.text(.transcriptMarkdown, "2026-11-03_100000_cccc", store)
            .contains("**[00:00] Priya Raman:** Hi, shall we start?"))
    }

    @Test func guardSaveAssignmentsRejectsUnknownPersonaAndBadLines() throws {
        let root = try TempRoot()
        let (store, dir) = try setUp(root)
        var unknown = SpeakerAssignments()
        unknown.assignTrack(.others, to: "p-nobody")
        #expect(throws: PersonaError.unknownPersona(id: "p-nobody")) {
            try dir.saveAssignments(unknown, meetingID: "2026-11-03_100000_cccc")
        }
        var outside = SpeakerAssignments()
        try outside.assign(lines: [3], to: "p-00000001", in: t)
        try store.saveTranscript(Array(t.prefix(2)), id: "2026-11-03_100000_cccc")
        #expect(throws: PersonaError.lineOutOfRange(index: 3, count: 2)) {
            try dir.saveAssignments(outside, meetingID: "2026-11-03_100000_cccc")
        }
        #expect(try store.loadSpeakerAssignments(id: "2026-11-03_100000_cccc") == nil)
    }

    @Test func determinismOfRerender() throws {
        var outs: [Data] = []
        for _ in 0..<2 {
            let root = try TempRoot()
            let (store, dir) = try setUp(root)
            _ = try dir.merge("p-00000002", into: "p-00000001")
            outs.append(try Data(contentsOf: try store.url(for: .transcriptMarkdown, meetingID: "2026-11-02_100000_bbbb")))
        }
        #expect(outs[0] == outs[1])
    }
}

@Suite("TagSuggester")
struct TagSuggesterTests {
    let t = PersonaFixtures.transcript
    let book = try! PersonaFixtures.book()

    func meeting(_ id: String, title: String = "Advisor sync", event: String? = nil,
                 attendees: [String]? = nil, day: Double = 0) -> Meeting {
        Meeting(id: id, title: title, createdAt: PersonaFixtures.t0.addingTimeInterval(day * 86_400), mode: .call,
                attendees: attendees, calendarEventID: event)
    }

    func tagged(_ track: Speaker, _ persona: String) -> SpeakerAssignments {
        var a = SpeakerAssignments(); a.assignTrack(track, to: persona); return a
    }

    @Test func sameCalendarEventWinsOverSameTitle() {
        let history = [
            TaggedMeeting(meeting: meeting("m1", event: "E1", day: 1), assignments: tagged(.others, "p-00000001")),
            TaggedMeeting(meeting: meeting("m2", title: "advisor  SYNC", day: 2), assignments: tagged(.others, "p-00000002")),
        ]
        let s = TagSuggester.suggestions(for: meeting("now", event: "E1", day: 3), transcript: t, current: nil,
                                         book: book, history: history)
        #expect(s.tracks == [TrackSuggestion(track: .others, personaID: "p-00000001", name: "Priya Raman",
                                             reason: .sameEvent(meetingID: "m1"))])
    }

    @Test func sameTitleNewestFirst() {
        let history = [
            TaggedMeeting(meeting: meeting("m1", day: 1), assignments: tagged(.others, "p-00000001")),
            TaggedMeeting(meeting: meeting("m2", title: "Advisor Sync", day: 2), assignments: tagged(.others, "p-00000002")),
        ]
        let s = TagSuggester.suggestions(for: meeting("now", day: 3), transcript: t, current: nil, book: book, history: history)
        #expect(s.tracks.map(\.personaID) == ["p-00000002"])
        #expect(s.tracks.first?.reason == .sameTitle(meetingID: "m2"))
    }

    @Test func oneAttendeeOnACallSuggestsOthers() {
        let s = TagSuggester.suggestions(for: meeting("now", attendees: ["priya raman"]), transcript: t, current: nil,
                                         book: book, history: [])
        #expect(s.tracks == [TrackSuggestion(track: .others, personaID: "p-00000001", name: "Priya Raman", reason: .attendee)])
        #expect(s.people == [PersonSuggestion(name: "priya raman", personaID: "p-00000001")])
    }

    @Test func unknownAttendeesAreOfferedAsNewPersonas() {
        let s = TagSuggester.suggestions(for: meeting("now", attendees: ["Sam Lee", "Alex Kim", "Alex Kim", " "]),
                                         transcript: t, current: nil, book: book, history: [])
        #expect(s.tracks.isEmpty)   // two people on one track: nothing to propose
        #expect(s.people == [PersonSuggestion(name: "Sam Lee", personaID: "p-00000002"),
                             PersonSuggestion(name: "Alex Kim", personaID: nil)])
    }

    @Test func alreadyTaggedTracksAndDeletedPersonasAreSkipped() {
        let history = [TaggedMeeting(meeting: meeting("m1", day: 1), assignments: tagged(.others, "p-gone"))]
        let s1 = TagSuggester.suggestions(for: meeting("now", day: 3), transcript: t, current: nil, book: book, history: history)
        #expect(s1.tracks.isEmpty)
        let s2 = TagSuggester.suggestions(for: meeting("now", attendees: ["Priya Raman"], day: 3), transcript: t,
                                          current: tagged(.others, "p-00000002"), book: book, history: [])
        #expect(s2.tracks.isEmpty)
    }

    @Test func theMeetingItselfAndTracksNotInTheTranscriptAreIgnored() {
        let history = [TaggedMeeting(meeting: meeting("now"), assignments: tagged(.others, "p-00000001")),
                       TaggedMeeting(meeting: meeting("m1", day: 1), assignments: tagged(.room, "p-00000001"))]
        let s = TagSuggester.suggestions(for: meeting("now", day: 3), transcript: t, current: nil, book: book, history: history)
        #expect(s.tracks.isEmpty)
    }

    @Test func suggestionsNeverChangeAssignments() {
        let current = SpeakerAssignments()
        let s = TagSuggester.suggestions(for: meeting("now", attendees: ["Priya Raman"]), transcript: t, current: current,
                                         book: book, history: [])
        #expect(!s.tracks.isEmpty)
        #expect(current.isEmpty)
        let applied = s.applying(s.tracks[0], to: current)
        #expect(applied.tracks == [.others: "p-00000001"])
    }

    @Test func determinismIgnoresHistoryOrder() {
        let h = [
            TaggedMeeting(meeting: meeting("m1", day: 1), assignments: tagged(.others, "p-00000001")),
            TaggedMeeting(meeting: meeting("m2", day: 1), assignments: tagged(.others, "p-00000002")),
        ]
        let a = TagSuggester.suggestions(for: meeting("now", day: 3), transcript: t, current: nil, book: book, history: h)
        let b = TagSuggester.suggestions(for: meeting("now", day: 3), transcript: t, current: nil, book: book,
                                         history: h.reversed())
        #expect(a == b)
        #expect(a.tracks.first?.personaID == "p-00000002")   // same day: larger id is newer
    }

    @Test func directoryHistoryReadsTaggedMeetings() throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        try store.create(StoreFixtures.meeting(id: "2026-11-01_100000_aaaa"))
        try store.create(StoreFixtures.meeting(id: "2026-11-02_100000_bbbb"))
        try store.saveSpeakerAssignments(tagged(.others, "p-1"), id: "2026-11-02_100000_bbbb")
        let h = try PersonaDirectory(store: store).history()
        #expect(h.map(\.meeting.id) == ["2026-11-02_100000_bbbb"])
    }
}
