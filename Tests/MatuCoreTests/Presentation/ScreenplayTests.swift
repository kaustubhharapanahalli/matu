import Foundation
import Testing
@testable import MatuCore

@Suite("Transcript screenplay")
struct ScreenplayTests {
    static let names: [Speaker: String] = [.me: "Me", .others: "Advisor", .room: "Room"]

    static func seg(_ t: Double, _ s: Speaker, _ text: String) -> TranscriptSegment {
        TranscriptSegment(start: t, end: t + 1, speaker: s, text: text)
    }

    @Test("Functional: the fixture call reads as a screenplay with its Mark as a ruled marker")
    func fixture() throws {
        let segments = try SummaryFixtures.transcript()
        let rows = TranscriptPresentation.rows(segments: segments, notes: try SummaryFixtures.notes(), names: Self.names)
        let lines = Screenplay.lines(rows)
        #expect(lines.count == segments.count + 1)
        let markers = lines.filter { if case .marker = $0 { return true } else { return false } }
        #expect(markers == [.marker(time: 216, label: "Marker · 03:36")])
        // A speaker label appears exactly where the speaker changes or after a marker.
        var previous: Speaker?
        for line in lines {
            switch line {
            case .marker: previous = nil
            case let .speech(index, _, speaker, text, _):
                let s = segments[index]
                #expect(text == s.text)
                #expect((speaker != nil) == (s.speaker != previous))
                if let speaker { #expect(speaker == Self.names[s.speaker]) }
                previous = s.speaker
            }
        }
    }

    @Test("Consecutive lines by one speaker show the label once")
    func continuation() {
        let rows = TranscriptPresentation.rows(segments: [Self.seg(1, .others, "a"), Self.seg(2, .others, "b"),
                                                          Self.seg(3, .me, "c")], notes: [], names: Self.names)
        #expect(Screenplay.lines(rows) == [
            .speech(index: 0, time: 1, speaker: "Advisor", text: "a", isMe: false),
            .speech(index: 1, time: 2, speaker: nil, text: "b", isMe: false),
            .speech(index: 2, time: 3, speaker: "Me", text: "c", isMe: true),
        ])
    }

    @Test("Guard: a marker breaks the run, so the next line names its speaker again")
    func markerBreaks() {
        let rows = TranscriptPresentation.rows(segments: [Self.seg(1, .others, "a"), Self.seg(5, .others, "b")],
                                               notes: [NoteLine(text: "warm-up", time: 3, isMark: true)], names: Self.names)
        #expect(Screenplay.lines(rows) == [
            .speech(index: 0, time: 1, speaker: "Advisor", text: "a", isMe: false),
            .marker(time: 3, label: "Marker · 00:03 · warm-up"),
            .speech(index: 1, time: 5, speaker: "Advisor", text: "b", isMe: false),
        ])
    }

    @Test("Guard: a renamed speaker shows the new name")
    func renamed() {
        let rows = TranscriptPresentation.rows(segments: [Self.seg(1, .others, "a")], notes: [],
                                               names: [.others: "Priya"])
        #expect(Screenplay.lines(rows).first == .speech(index: 0, time: 1, speaker: "Priya", text: "a", isMe: false))
    }

    @Test("Guard: no rows give no lines")
    func empty() {
        #expect(Screenplay.lines([]).isEmpty)
    }

    @Test("Guard: a filtered search shows every remaining line's speaker, since its neighbours are hidden")
    func filtered() {
        let rows = TranscriptPresentation.rows(segments: [Self.seg(1, .others, "seed one"), Self.seg(2, .others, "x"),
                                                          Self.seg(3, .others, "seed two")],
                                               notes: [], names: Self.names, query: "seed")
        #expect(Screenplay.lines(rows, filtered: true).map { line -> String? in
            if case let .speech(_, _, s, _, _) = line { return s } else { return nil }
        } == ["Advisor", "Advisor"])
    }

    @Test("Determinism")
    func determinism() throws {
        let rows = TranscriptPresentation.rows(segments: try SummaryFixtures.transcript(),
                                               notes: try SummaryFixtures.notes(), names: Self.names)
        #expect(Screenplay.lines(rows) == Screenplay.lines(rows))
    }
}
