import Foundation
import Testing
@testable import MatuCore

/// Unit tests for the "Search" block.
@Suite("MeetingSearch")
struct MeetingSearchTests {
    /// A store with one meeting holding the given transcript, notes and summary.
    private func storeWith(
        _ tmp: TempRoot,
        id: String = "m1",
        title: String = "Weekly sync",
        offset: TimeInterval = 0,
        transcript: [TranscriptSegment]? = nil,
        notes: [NoteLine]? = nil,
        summary: Summary? = nil
    ) throws -> MeetingStore {
        let store = MeetingStore(root: tmp.url)
        try addMeeting(store, id: id, title: title, offset: offset,
                       transcript: transcript, notes: notes, summary: summary)
        return store
    }

    private func addMeeting(
        _ store: MeetingStore, id: String, title: String, offset: TimeInterval = 0,
        transcript: [TranscriptSegment]? = nil, notes: [NoteLine]? = nil, summary: Summary? = nil
    ) throws {
        try store.create(StoreFixtures.meeting(id: id, title: title, offset: offset))
        if let transcript { try store.saveTranscript(transcript, id: id) }
        if let notes { try store.saveNotes(notes, markdown: "", id: id) }
        if let summary { try store.saveSummary(summary, markdown: "", id: id) }
    }

    private func seg(_ start: Double, _ text: String, _ speaker: Speaker = .others) -> TranscriptSegment {
        TranscriptSegment(start: start, end: start + 2, speaker: speaker, text: text)
    }

    @Test("Empty or whitespace-only query returns no hits", arguments: ["", "   ", "\n\t "])
    func emptyQuery(query: String) throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: [seg(0, "anything at all")])
        #expect(try MeetingSearch(store: store).search(query).isEmpty)
    }

    @Test("Matching ignores case")
    func caseInsensitive() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: [seg(5, "The Budget is final")])
        let hits = try MeetingSearch(store: store).search("bUDGET")
        try #require(hits.count == 1)
        #expect(hits.first?.field == .transcript)
    }

    @Test("Matching ignores diacritics, both ways")
    func diacriticInsensitive() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: [seg(1, "Meet at the Café near Zoë's"), seg(9, "the cafe again")])
        let search = MeetingSearch(store: store)
        #expect(try search.search("cafe").map(\.time) == [1, 9])
        #expect(try search.search("CAFÉ").map(\.time) == [1, 9])
        #expect(try search.search("zoe").map(\.time) == [1])
    }

    @Test("Letters without a Unicode decomposition (ø, ł, ß, æ) fold to plain Latin letters")
    func nonDecomposingLetters() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: [seg(3, "Søren, Łukasz and Ægir met on Hauptstraße")])
        let search = MeetingSearch(store: store)
        let hit = try #require(try search.search("soren lukasz aegir hauptstrasse").first)
        #expect(hit.matchRanges.map { String(hit.snippet[$0]) } == ["Søren", "Łukasz", "Ægir", "Hauptstraße"])
        #expect(try search.search("SØREN").count == 1)
        // A partial match inside an expanded letter maps back to the whole letter.
        let partial = try #require(try search.search("hauptstras").first)
        #expect(String(partial.snippet[partial.matchRanges[0]]) == "Hauptstraß")
    }

    @Test("All words must match within the same item")
    func allWordsSameItem() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: [
            seg(0, "alpha only here"), seg(10, "beta only here"), seg(20, "beta and then alpha"),
        ])
        let hits = try MeetingSearch(store: store).search("alpha beta")
        #expect(hits.map(\.time) == [20])
    }

    @Test("Transcript hits carry the segment start time and speaker")
    func transcriptHitMetadata() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, title: "Planning", transcript: [seg(42.5, "ship the release", .me)])
        let hit = try #require(try MeetingSearch(store: store).search("release").first)
        #expect(hit.meetingID == "m1")
        #expect(hit.meetingTitle == "Planning")
        #expect(hit.meetingDate == StoreFixtures.baseDate)
        #expect(hit.time == 42.5)
        #expect(hit.speaker == .me)
        #expect(hit.itemIndex == 0)
    }

    @Test("Title hits have no time or speaker")
    func titleHit() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, title: "Quarterly roadmap review")
        let hits = try MeetingSearch(store: store).search("roadmap")
        try #require(hits.count == 1)
        #expect(hits[0].field == .title && hits[0].time == nil && hits[0].speaker == nil)
        #expect(hits[0].snippet == "Quarterly roadmap review")
    }

    @Test("Note hits have no time, even when the note was timed")
    func noteHit() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, notes: [NoteLine(text: "follow up on invoices", time: 33),
                                               NoteLine(text: "", time: 40, isMark: true)])
        let hits = try MeetingSearch(store: store).search("invoices")
        try #require(hits.count == 1)
        #expect(hits[0].field == .notes && hits[0].time == nil && hits[0].speaker == nil)
        #expect(hits[0].itemIndex == 0)
    }

    @Test("Summary topics: titles, summaries and labelled points are searchable and keep their times")
    func topicHits() throws {
        let tmp = try TempRoot()
        let summary = Summary(
            templateID: "general", overview: "o",
            topics: [SummaryTopic(title: "Venue shortlist", time: 30, summary: "Two halls compared.",
                                  points: [SummaryPoint(label: "Cost", text: "The riverside hall is cheaper.", time: 44),
                                           SummaryPoint(label: nil, text: "Parking is limited.", time: nil)])],
            sections: [], filledNotes: [], model: "m")
        let search = MeetingSearch(store: try storeWith(tmp, summary: summary))
        #expect(try search.search("halls").map(\.time) == [30])
        #expect(try search.search("riverside").map(\.time) == [44])
        #expect(try search.search("cost riverside").count == 1)
        #expect(try search.search("parking").map(\.time) == [nil])
    }

    @Test("Summary: overview, item text, item owner and filled notes are searchable; timed items keep their time")
    func summaryHits() throws {
        let tmp = try TempRoot()
        let summary = Summary(
            templateID: "general",
            overview: "The team agreed on the launch date.",
            sections: [
                SummarySection(title: "Action items", items: [
                    SummaryItem(text: "Send the deck", time: 61, owner: "Priya Raman"),
                    SummaryItem(text: "Book the venue", time: nil, owner: nil),
                ]),
            ],
            filledNotes: [FilledNote(note: NoteLine(text: "pricing", time: 90), detail: "Tiered pricing chosen")],
            model: "m")
        let store = try storeWith(tmp, summary: summary)
        let search = MeetingSearch(store: store)
        let overview = try search.search("launch")
        try #require(overview.count == 1)
        #expect(overview[0].field == .summary && overview[0].time == nil)
        let owner = try search.search("priya")
        try #require(owner.count == 1)
        #expect(owner[0].time == 61)
        #expect(owner[0].snippet.contains("Send the deck"))
        // Text and owner of the same item count as one item.
        #expect(try search.search("deck raman").count == 1)
        #expect(try search.search("venue").map(\.time) == [nil])
        let filled = try search.search("tiered")
        try #require(filled.count == 1)
        #expect(filled[0].time == 90)
    }

    @Test("Short items are their own snippet; ranges point at the matched words")
    func shortSnippet() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: [seg(0, "We picked Café Luna")])
        let hit = try #require(try MeetingSearch(store: store).search("luna cafe").first)
        #expect(hit.snippet == "We picked Café Luna")
        #expect(hit.matchRanges.map { String(hit.snippet[$0]) } == ["Luna", "Café"])
    }

    @Test("Long items are cut to about 60 characters either side, marked with an ellipsis")
    func longSnippet() throws {
        let tmp = try TempRoot()
        let before = String(repeating: "a", count: 200)
        let after = String(repeating: "b", count: 200)
        let store = try storeWith(tmp, transcript: [seg(0, before + " NEEDLE " + after)])
        let hit = try #require(try MeetingSearch(store: store).search("needle").first)
        #expect(hit.snippet.hasPrefix("…") && hit.snippet.hasSuffix("…"))
        #expect(hit.snippet.count == 1 + 60 + 6 + 60 + 1)
        #expect(hit.matchRanges.count == 1)
        #expect(String(hit.snippet[hit.matchRanges[0]]) == "NEEDLE")
    }

    @Test("Line breaks in an item become spaces in the snippet")
    func snippetNewlines() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, notes: [NoteLine(text: "first line\nsecond word\r\nthird", time: nil)])
        let hit = try #require(try MeetingSearch(store: store).search("second").first)
        #expect(hit.snippet == "first line second word third")
        #expect(String(hit.snippet[hit.matchRanges[0]]) == "second")
    }

    @Test("Order: meeting date newest first, then field, then time")
    func ordering() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        try addMeeting(store, id: "old", title: "Topic old", offset: -86_400,
                       transcript: [seg(30, "topic later"), seg(5, "topic early")])
        try addMeeting(store, id: "new", title: "Topic new", offset: 0,
                       transcript: [seg(7, "topic here")],
                       notes: [NoteLine(text: "topic note", time: 1)],
                       summary: Summary(templateID: "g", overview: "topic overview",
                                        sections: [SummarySection(title: "S", items: [SummaryItem(text: "topic item", time: 3)])],
                                        filledNotes: [], model: "m"))
        let hits = try MeetingSearch(store: store).search("topic")
        let keys = hits.map { "\($0.meetingID):\($0.field):\($0.time.map { String($0) } ?? "-")" }
        #expect(keys == [
            "new:title:-", "new:transcript:7.0", "new:notes:-", "new:summary:-", "new:summary:3.0",
            "old:title:-", "old:transcript:5.0", "old:transcript:30.0",
        ])
    }

    @Test("limit caps the number of hits, keeping the first ones in order")
    func limitCaps() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp, transcript: (0..<10).map { seg(Double($0), "word \($0)") })
        let search = MeetingSearch(store: store)
        #expect(try search.search("word", limit: 3).map(\.time) == [0, 1, 2])
        #expect(try search.search("word").count == 10)
        #expect(try search.search("word", limit: 0).isEmpty)
    }

    @Test("Guard: a negative limit throws")
    func negativeLimit() throws {
        let tmp = try TempRoot()
        let store = try storeWith(tmp)
        #expect(throws: SearchError.invalidLimit(-1)) { _ = try MeetingSearch(store: store).search("x", limit: -1) }
    }

    @Test("Guard: unreadable meetings and files are reported, and the rest is still searched")
    func problemsReported() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        try addMeeting(store, id: "good", title: "Fine", transcript: [seg(0, "needle here")])
        try addMeeting(store, id: "badtranscript", title: "Needle title", transcript: [seg(0, "x")])
        try Data("nope".utf8).write(to: store.url(for: .transcriptJSON, meetingID: "badtranscript"))
        try addMeeting(store, id: "badmeeting", title: "x")
        try Data("nope".utf8).write(to: store.url(for: .meetingJSON, meetingID: "badmeeting"))

        let report = try MeetingSearch(store: store).searchReport("needle")
        #expect(Set(report.hits.map(\.meetingID)) == ["good", "badtranscript"])
        // The title of the meeting with the corrupt transcript is still found.
        #expect(report.hits.contains { $0.meetingID == "badtranscript" && $0.field == .title })
        #expect(report.problems.map(\.folderName) == ["badmeeting", "badtranscript"])
        guard case .corrupt(_, let file, _) = report.problems[1].error else {
            Issue.record("expected corrupt transcript"); return
        }
        #expect(file == .transcriptJSON)
    }

    @Test("Determinism: the same search twice gives identical hits")
    func deterministic() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url)
        try addMeeting(store, id: "a", title: "same", offset: 0, transcript: [seg(1, "same")])
        try addMeeting(store, id: "b", title: "same", offset: 0, transcript: [seg(1, "same")])
        let search = MeetingSearch(store: store)
        let first = try search.search("same")
        #expect(first == (try search.search("same")))
        // Equal dates are ordered by meeting id, descending, like the library list.
        #expect(first.map(\.meetingID) == ["b", "b", "a", "a"])
    }
}
