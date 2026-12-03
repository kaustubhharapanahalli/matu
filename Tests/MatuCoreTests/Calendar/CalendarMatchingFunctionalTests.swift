import Foundation
import Testing
@testable import MatuCore

/// Functional test for the calendar-matching block
///: a fixture day of raw calendar rows goes
/// through link extraction → `CalendarEvent` → `CalendarMatcher` → consent
/// message, the same path the EventKit adapter and the recorder use.
@Suite("Calendar matching — functional")
struct CalendarMatchingFunctionalTests {
    /// One raw row, shaped like what a calendar stores (URL field, location,
    /// notes) rather than like `CalendarEvent`.
    struct Row: Decodable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var attendees: [String]
        var url: URL?
        var location: String?
        var notes: String?
    }

    /// Monday 2026-11-30, all times UTC. Six events: an all-day holiday, a
    /// standup, a 1:1 overlapping a design review, an interview and focus time.
    static let fixtureJSON = #"""
    [
      {"id": "e1-holiday", "title": "Company holiday", "start": "2026-11-30T00:00:00Z", "end": "2026-12-01T00:00:00Z",
       "attendees": []},
      {"id": "e2-standup", "title": "Team Standup", "start": "2026-11-30T09:30:00Z", "end": "2026-11-30T09:45:00Z",
       "attendees": ["Priya", "Lee", "Ana"],
       "notes": "Join with Google Meet: https://meet.google.com/abc-defg-hij\nMore phone numbers: https://tel.meet/abc-defg-hij"},
      {"id": "e3-one-on-one", "title": " Sam / Alex 1:1 ", "start": "2026-11-30T10:00:00Z", "end": "2026-11-30T10:30:00Z",
       "attendees": ["Sam"], "location": "https://us02web.zoom.us/j/123456789?pwd=xyz"},
      {"id": "e4-design", "title": "Design review", "start": "2026-11-30T10:15:00Z", "end": "2026-11-30T11:15:00Z",
       "attendees": ["Priya", "Lee"], "location": "Room 4.12", "url": "https://docs.example.com/design-doc"},
      {"id": "e5-interview", "title": "Interview: backend candidate", "start": "2026-11-30T14:00:00Z", "end": "2026-11-30T15:00:00Z",
       "attendees": ["Jordan Lee"],
       "notes": "Microsoft Teams meeting\nJoin: <https://teams.microsoft.com/l/meetup-join/19%3ameeting_ABC%40thread.v2/0>\nHelp: https://aka.ms/JoinTeamsMeeting"},
      {"id": "e6-focus", "title": "Focus time", "start": "2026-11-30T16:00:00Z", "end": "2026-11-30T18:00:00Z",
       "attendees": []}
    ]
    """#

    static let templates = [
        SummaryTemplate(id: "one-on-one", name: "1:1", sections: ["Notes"], titleKeywords: ["1:1"]),
        SummaryTemplate(id: "standup", name: "Standup", sections: ["Updates"], titleKeywords: ["standup"]),
        SummaryTemplate(id: "interview", name: "Interview", sections: ["Signals"], titleKeywords: ["interview"]),
    ]

    static func loadDay() throws -> [CalendarEvent] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rows = try decoder.decode([Row].self, from: Data(fixtureJSON.utf8))
        return rows.map {
            CalendarEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end, attendees: $0.attendees,
                          meetingURL: MeetingLinkExtractor.meetingURL(eventURL: $0.url, location: $0.location,
                                                                      notes: $0.notes))
        }
    }

    static func time(_ hhmm: String) -> Date {
        ISO8601DateFormatter().date(from: "2026-11-30T\(hhmm):00Z")!
    }

    struct Expectation: CustomTestStringConvertible, Sendable {
        var time: String
        var mode: CaptureMode
        var id: String?
        var title: String? = nil
        var template: String? = nil
        var othersName: String? = nil
        var testDescription: String { "\(time) \(mode.rawValue) → \(id ?? "none")" }
    }

    static let expectations: [Expectation] = [
        // Only the all-day event is on; the standup is 90 min away.
        .init(time: "08:00", mode: .call, id: nil),
        // Standup starts in 8 minutes.
        .init(time: "09:22", mode: .call, id: "e2-standup", title: "Team Standup", template: "standup"),
        // Standup ended 3 minutes ago; the 1:1 is 12 minutes away (outside the 10-minute lead).
        .init(time: "09:48", mode: .call, id: "e2-standup"),
        // Standup ended 6 minutes ago (outside the 5-minute trail); the 1:1 starts in 9.
        .init(time: "09:51", mode: .call, id: "e3-one-on-one", othersName: "Sam"),
        // 1:1 in progress (Zoom link) overlaps the design review starting in 3 minutes:
        // a call prefers the event with a join link…
        .init(time: "10:12", mode: .call, id: "e3-one-on-one", title: "Sam / Alex 1:1",
              template: "one-on-one", othersName: "Sam"),
        // …in person, the closer start wins.
        .init(time: "10:12", mode: .inPerson, id: "e4-design", title: "Design review", template: "general"),
        // The 1:1 ended 10 minutes ago; the design review is in progress.
        .init(time: "10:40", mode: .call, id: "e4-design"),
        .init(time: "13:55", mode: .call, id: "e5-interview", template: "interview", othersName: "Jordan Lee"),
        // Interview ended 30 minutes ago; focus time is 30 minutes away.
        .init(time: "15:30", mode: .call, id: nil),
        .init(time: "16:30", mode: .inPerson, id: "e6-focus", template: "general"),
    ]

    @Test("The fixture day decodes and its join links are extracted")
    func fixtureLinks() throws {
        let day = try Self.loadDay()
        #expect(day.count == 6)
        let links = Dictionary(uniqueKeysWithValues: day.map { ($0.id, $0.meetingURL?.absoluteString) })
        #expect(links["e2-standup"] == "https://meet.google.com/abc-defg-hij")
        #expect(links["e3-one-on-one"] == "https://us02web.zoom.us/j/123456789?pwd=xyz")
        #expect(links["e4-design"] == .some(nil))  // a document URL is not a join link
        #expect(links["e5-interview"] == "https://teams.microsoft.com/l/meetup-join/19%3ameeting_ABC%40thread.v2/0")
        #expect(links["e1-holiday"] == .some(nil))
    }

    @Test("Matcher at several times of the fixture day", arguments: expectations)
    func matchesThroughTheDay(_ x: Expectation) throws {
        let day = try Self.loadDay()
        let matcher = CalendarMatcher(templates: Self.templates, defaultTemplateID: "general")
        let m = matcher.match(events: day, at: Self.time(x.time), mode: x.mode)
        #expect(m?.event.id == x.id)
        if let title = x.title { #expect(m?.suggestedTitle == title) }
        if let template = x.template { #expect(m?.templateID == template) }
        #expect(m?.othersName == x.othersName)
    }

    @Test("A 1:1 match yields a consent message addressed to the other person")
    func consentForMatch() throws {
        let matcher = CalendarMatcher(templates: Self.templates, defaultTemplateID: "general")
        let m = try #require(matcher.match(events: try Self.loadDay(), at: Self.time("10:12"), mode: .call))
        let text = ConsentMessage.render(ConsentMessage.defaultText, attendees: m.attendees)
        #expect(text.hasPrefix("Hi Sam, I'm recording this call with Matu"))

        let standup = try #require(matcher.match(events: try Self.loadDay(), at: Self.time("09:22"), mode: .call))
        #expect(ConsentMessage.render("Hi {names}.", attendees: standup.attendees) == "Hi Priya, Lee and Ana.")
    }

    @Test("Determinism: matching the whole day twice, in shuffled order, gives identical bytes")
    func deterministicDay() throws {
        let matcher = CalendarMatcher(templates: Self.templates, defaultTemplateID: "general")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        func run(_ events: [CalendarEvent]) throws -> Data {
            try encoder.encode(Self.expectations.map { matcher.match(events: events, at: Self.time($0.time), mode: $0.mode) })
        }
        let day = try Self.loadDay()
        #expect(try run(day) == run(day.reversed()))
        #expect(try run(day) == run([day[3], day[0], day[5], day[1], day[4], day[2]]))
    }
}
