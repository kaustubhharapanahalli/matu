import Foundation
import Testing
@testable import MatuCore

/// Functional test for the "Meeting store" and "Search" blocks together: a
/// real folder tree of three meetings, listed and searched end to end.
@Suite("Store functional")
struct StoreFunctionalTests {
    @Test("Three meetings on disk: list, then search a transcript phrase, a summary owner and a note")
    func threeMeetings() throws {
        let tmp = try TempRoot()
        let store = MeetingStore(root: tmp.url.appendingPathComponent("Meetings"))
        let day: TimeInterval = 86_400

        // 1. Oldest: an in-person design review.
        let review = StoreFixtures.meeting(id: "2026-11-28_100000_aaaa", title: "Design review",
                                           offset: -2 * day, mode: .inPerson)
        try store.create(review)
        try store.saveTranscript([
            TranscriptSegment(start: 0, end: 4, speaker: .room, text: "Let's look at the onboarding screens."),
            TranscriptSegment(start: 4, end: 9, speaker: .room, text: "The empty state needs a clearer call to action."),
        ], id: review.id)
        try store.saveNotes([NoteLine(text: "Revisit colour contrast on the settings page", time: 6)],
                            markdown: "- Revisit colour contrast on the settings page\n", id: review.id)

        // 2. Middle: a call with a summary naming an owner.
        let call = StoreFixtures.meeting(id: "2026-11-29_150000_bbbb", title: "Vendor call", offset: -day)
        try store.create(call)
        try store.saveTranscript([
            TranscriptSegment(start: 0, end: 3, speaker: .me, text: "Thanks for joining."),
            TranscriptSegment(start: 3, end: 8, speaker: .others, text: "We can deliver the hardware by the end of January."),
        ], id: call.id)
        let summary = Summary(
            templateID: "general", overview: "Delivery date agreed.",
            sections: [SummarySection(title: "Action items", items: [
                SummaryItem(text: "Confirm shipping address", time: 5, owner: "Søren Kierkegaard"),
            ])],
            filledNotes: [], model: "test-model")
        try store.saveSummary(summary, markdown: "## Action items\n- Confirm shipping address (Søren)\n", id: call.id)
        try store.writeText("**Me** Thanks for joining.\n", to: .transcriptMarkdown, id: call.id)

        // 3. Newest: imported, transcript only.
        let lecture = StoreFixtures.meeting(id: "2026-11-30_090000_cccc", title: "Lecture import",
                                            offset: 0, mode: .imported)
        try store.create(lecture)
        try store.saveTranscript([
            TranscriptSegment(start: 12, end: 20, speaker: .room, text: "Graph neural networks propagate information along edges."),
        ], id: lecture.id)

        // Listing: newest first, nothing reported.
        let listing = try store.list()
        #expect(listing.meetings.map(\.id) == [lecture.id, call.id, review.id])
        #expect(listing.problems.isEmpty)
        #expect(try store.loadSummary(id: review.id) == nil)
        #expect(try store.loadNotes(id: lecture.id) == nil)

        let search = MeetingSearch(store: store)

        // A phrase inside one transcript segment, typed in a different case.
        let phrase = try search.search("HARDWARE end of january")
        #expect(phrase.count == 1)
        let p = try #require(phrase.first)
        #expect(p.meetingID == call.id && p.field == .transcript && p.time == 3 && p.speaker == .others)
        #expect(p.snippet == "We can deliver the hardware by the end of January.")

        // A person's name in a summary item's owner, without the diacritic.
        let owner = try search.search("soren")
        #expect(owner.count == 1)
        let o = try #require(owner.first)
        #expect(o.meetingID == call.id && o.field == .summary && o.time == 5)
        #expect(o.matchRanges.map { String(o.snippet[$0]) } == ["Søren"])

        // A typed note; the British spelling is matched as typed.
        let note = try search.search("contrast colour")
        #expect(note.map(\.meetingID) == [review.id])
        #expect(note.first?.field == .notes)

        // Words split across two segments do not match.
        #expect(try search.search("onboarding empty").isEmpty)

        // A word in several meetings comes back newest meeting first.
        let common = try search.search("a", limit: 100)
        #expect(Set(common.map(\.meetingID)) == [lecture.id, call.id, review.id])
        let dates = common.map(\.meetingDate)
        #expect(dates == dates.sorted(by: >))

        // Files on disk are the ones the folder format lists.
        let callFiles = try FileManager.default.contentsOfDirectory(
            atPath: tmp.url.appendingPathComponent("Meetings/\(call.id)").path).sorted()
        #expect(callFiles == ["meeting.json", "summary.json", "summary.md", "transcript.json", "transcript.md"])

        // Trashing a meeting removes it from listing and search.
        let trashing = MeetingStore(root: store.root, trash: FolderTrash(folder: tmp.url.appendingPathComponent("Trash")))
        try trashing.moveToTrash(id: call.id)
        #expect(try store.list().meetings.map(\.id) == [lecture.id, review.id])
        #expect(try search.search("soren").isEmpty)
    }
}
