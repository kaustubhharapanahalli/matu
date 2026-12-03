import Foundation
import Testing
@testable import MatuCore

/// Unit tests for `CalendarMatcher`.
@Suite("CalendarMatcher")
struct CalendarMatcherTests {
    /// 2026-11-30 10:00:00 UTC.
    static let t0 = Date(timeIntervalSince1970: 1_796_032_800)

    static let templates = [
        SummaryTemplate(id: "one-on-one", name: "1:1", sections: ["Notes"], titleKeywords: ["1:1", "one on one"]),
        SummaryTemplate(id: "standup", name: "Standup", sections: ["Updates"], titleKeywords: ["standup", "stand-up"]),
        SummaryTemplate(id: "interview", name: "Interview", sections: ["Signals"], titleKeywords: ["interview"]),
    ]

    let matcher = CalendarMatcher(templates: templates, defaultTemplateID: "general")

    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    static func event(_ id: String, _ title: String = "Sync", from start: Double, to end: Double,
                      attendees: [String] = [], url: String? = nil) -> CalendarEvent {
        CalendarEvent(id: id, title: title, start: at(start), end: at(end),
                      attendees: attendees, meetingURL: url.flatMap(URL.init(string:)))
    }

    @Test("An event in progress is matched")
    func inProgress() {
        let e = Self.event("a", from: -10, to: 20)
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call)?.event == e)
    }

    /// Event start/end in minutes relative to `at`, and whether it is a candidate.
    /// Windows: starts within the next 10 min (inclusive), in progress, or ended
    /// within the last 5 min (inclusive).
    @Test("Window boundaries: start up to 10 min ahead, end up to 5 min behind",
          arguments: [
              (10.0, 40.0, true),     // starts in exactly 10 min
              (10.01, 40.0, false),   // starts just over 10 min ahead
              (-60.0, -5.0, true),    // ended exactly 5 min ago
              (-60.0, -5.01, false),  // ended just over 5 min ago
              (-30.0, 0.0, true),     // ends right now
              (0.0, 30.0, true),      // starts right now
              (-120.0, 120.0, true),  // long event in progress
          ])
    func windows(_ start: Double, _ end: Double, _ matched: Bool) {
        let e = Self.event("a", from: start, to: end)
        #expect((matcher.match(events: [e], at: Self.t0, mode: .inPerson) != nil) == matched)
    }

    @Test("No events gives no match")
    func noEvents() {
        #expect(matcher.match(events: [], at: Self.t0, mode: .call) == nil)
    }

    @Test("All-day events are never matched",
          arguments: [
              (-600.0, 840.0),    // 24 h starting at midnight
              (-600.0, 2280.0),   // 48 h starting at midnight
              (-60.0, 1140.0),    // 20 h exactly, not at midnight
              (-60.0, 1440.0),    // 25 h (a DST day)
          ])
    func allDay(_ start: Double, _ end: Double) {
        let e = Self.event("allday", "Company offsite", from: start, to: end)
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call) == nil)
    }

    @Test("A long but not all-day event (19 h 59 min) can still match")
    func justUnderAllDay() {
        let e = Self.event("long", from: -60, to: -60 + 19 * 60 + 59)
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call)?.event == e)
    }

    @Test("An all-day event never hides a real meeting at the same time")
    func allDayDoesNotHide() {
        let day = Self.event("day", "Holiday", from: -600, to: 840)
        let real = Self.event("real", from: -5, to: 25)
        #expect(matcher.match(events: [day, real], at: Self.t0, mode: .call)?.event == real)
    }

    @Test("Call mode prefers the event with a join link, even if its start is further away")
    func callModePrefersLink() {
        let noLink = Self.event("a", from: 0, to: 30)
        let link = Self.event("b", from: -20, to: 40, url: "https://zoom.us/j/1")
        #expect(matcher.match(events: [noLink, link], at: Self.t0, mode: .call)?.event == link)
    }

    @Test("Outside call mode a join link gives no preference",
          arguments: [CaptureMode.inPerson, .imported])
    func linkIgnoredOutsideCalls(_ mode: CaptureMode) {
        let noLink = Self.event("a", from: 0, to: 30)
        let link = Self.event("b", from: -20, to: 40, url: "https://zoom.us/j/1")
        #expect(matcher.match(events: [link, noLink], at: Self.t0, mode: mode)?.event == noLink)
    }

    @Test("The event whose start is closest to now wins, ahead or behind")
    func closestStart() {
        let started = Self.event("a", from: -30, to: 30)
        let upcoming = Self.event("b", from: 8, to: 38)
        let justEnded = Self.event("c", from: -60, to: -2)
        #expect(matcher.match(events: [started, upcoming, justEnded], at: Self.t0, mode: .inPerson)?.event == upcoming)
        let soon = Self.event("d", from: 3, to: 33)
        let recent = Self.event("e", from: -4, to: 26)
        #expect(matcher.match(events: [soon, recent], at: Self.t0, mode: .inPerson)?.event == soon)
    }

    @Test("Equal starts are broken by id, whatever order the events come in")
    func idTieBreak() {
        let a = Self.event("a", from: -5, to: 25)
        let b = Self.event("b", from: -5, to: 55)
        let c = Self.event("c", from: 5, to: 35)  // same distance, other side
        for order in [[a, b, c], [c, b, a], [b, c, a]] {
            #expect(matcher.match(events: order, at: Self.t0, mode: .call)?.event == a)
        }
    }

    @Test("An event that ends before it starts is ignored")
    func invertedEvent() {
        let bad = Self.event("bad", from: 5, to: 2)  // both ends inside the window
        #expect(matcher.match(events: [bad], at: Self.t0, mode: .call) == nil)
    }

    @Test("Suggested title is the event title with surrounding whitespace removed")
    func title() {
        let e = Self.event("a", "  Design review \n", from: 0, to: 30)
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call)?.suggestedTitle == "Design review")
    }

    @Test("Template: first template with a whole-word keyword in the title, else the default",
          arguments: [
              ("Sam / Alex 1:1", "one-on-one"),
              ("One on One with Sam", "one-on-one"),
              ("Team STANDUP", "standup"),
              ("Daily stand-up", "standup"),
              ("standup-notes review", "standup"),
              ("Standups retro", "general"),       // not a whole word
              ("Interviewer training", "general"), // not a whole word
              ("Standup interview", "standup"),    // first template in order wins
              ("Quarterly planning", "general"),
              ("", "general"),
          ])
    func template(_ title: String, _ expected: String) {
        #expect(matcher.templateID(forTitle: title) == expected)
        let e = Self.event("a", title, from: 0, to: 30)
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call)?.templateID == expected)
    }

    @Test("Template order decides, not keyword order in the title")
    func templateOrder() {
        let reversed = CalendarMatcher(templates: Self.templates.reversed(), defaultTemplateID: "general")
        #expect(reversed.templateID(forTitle: "Standup interview") == "interview")
    }

    @Test("A keyword with no letters or digits never matches")
    func emptyKeyword() {
        let m = CalendarMatcher(
            templates: [SummaryTemplate(id: "blank", name: "B", sections: [], titleKeywords: ["", " ", "--"])],
            defaultTemplateID: "general")
        #expect(m.templateID(forTitle: "-- anything --") == "general")
    }

    @Test("othersName is set only when exactly one other attendee",
          arguments: [
              ([String](), nil as String?),
              (["Sam"], "Sam"),
              (["  Sam ", ""], "Sam"),
              (["Sam", "Sam"], "Sam"),
              (["Sam", "Priya"], nil),
          ])
    func othersName(_ attendees: [String], _ expected: String?) {
        let e = Self.event("a", from: 0, to: 30, attendees: attendees)
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call)?.othersName == expected)
    }

    @Test("Attendees are trimmed, without blanks or repeats, in event order")
    func attendees() {
        let e = Self.event("a", from: 0, to: 30, attendees: ["Priya ", "", "Sam", "Priya"])
        #expect(matcher.match(events: [e], at: Self.t0, mode: .call)?.attendees == ["Priya", "Sam"])
    }

    @Test("Determinism: the same input gives byte-identical encoded matches")
    func deterministic() throws {
        let events = [Self.event("b", "Standup", from: -5, to: 10, attendees: ["Sam"], url: "https://zoom.us/j/1"),
                      Self.event("a", "Standup", from: -5, to: 10, attendees: ["Lee"], url: "https://zoom.us/j/2")]
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let one = try enc.encode(matcher.match(events: events, at: Self.t0, mode: .call))
        let two = try enc.encode(matcher.match(events: events.reversed(), at: Self.t0, mode: .call))
        #expect(one == two)
        #expect(matcher.match(events: events, at: Self.t0, mode: .call)?.event.id == "a")
    }
}
