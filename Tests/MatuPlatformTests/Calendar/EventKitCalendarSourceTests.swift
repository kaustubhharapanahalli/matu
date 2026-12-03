import EventKit
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// A scripted backend: fixed permission state, fixed records, and a count of
/// how often the permission prompt was shown.
final class FakeBackend: EventStoreBackend, @unchecked Sendable {
    var status: CalendarAuthorization
    var grant: Result<Bool, Error>
    var stored: [EventRecord]
    private(set) var requests = 0
    private(set) var reads = 0

    init(status: CalendarAuthorization, grant: Result<Bool, Error> = .success(true), records: [EventRecord] = []) {
        self.status = status
        self.grant = grant
        self.stored = records
    }

    func authorization() -> CalendarAuthorization { status }
    func requestFullAccess() async throws -> Bool {
        requests += 1
        return try grant.get()
    }
    func records(from: Date, to: Date) -> [EventRecord] {
        reads += 1
        return stored
    }
}

struct PromptFailed: Error, Equatable {}

/// Unit tests for `EventKitCalendarSource`.
@Suite("EventKitCalendarSource")
struct EventKitCalendarSourceTests {
    static let t0 = Date(timeIntervalSince1970: 1_796_032_800)

    static func person(_ name: String?, _ email: String?, me: Bool = false, person: Bool = true) -> ParticipantRecord {
        ParticipantRecord(name: name, url: email.flatMap { URL(string: "mailto:\($0)") },
                          isCurrentUser: me, isPerson: person)
    }

    static func record(_ id: String, start: Double = 0, attendees: [ParticipantRecord] = [],
                       organizer: ParticipantRecord? = nil, url: String? = nil, location: String? = nil,
                       notes: String? = nil, cancelled: Bool = false, declined: Bool = false) -> EventRecord {
        EventRecord(id: id, title: "Event \(id)", start: t0.addingTimeInterval(start * 60),
                    end: t0.addingTimeInterval((start + 30) * 60), url: url.flatMap(URL.init(string:)),
                    location: location, notes: notes, attendees: attendees, organizer: organizer,
                    isCancelled: cancelled, currentUserDeclined: declined)
    }

    // MARK: Access guard

    @Test("Denied, restricted or write-only access throws accessDenied and reads nothing",
          arguments: [CalendarAuthorization.denied, .restricted, .writeOnly])
    func refusedAccessThrows(_ status: CalendarAuthorization) async {
        let backend = FakeBackend(status: status, records: [Self.record("a")])
        let source = EventKitCalendarSource(backend: backend)
        await #expect(throws: CalendarError.accessDenied) {
            try await source.events(from: Self.t0, to: Self.t0.addingTimeInterval(3600))
        }
        #expect(backend.requests == 0)
        #expect(backend.reads == 0)
    }

    @Test("Refusing at the prompt throws accessDenied, not an empty list")
    func refusedAtPrompt() async {
        let backend = FakeBackend(status: .notDetermined, grant: .success(false), records: [Self.record("a")])
        let source = EventKitCalendarSource(backend: backend)
        await #expect(throws: CalendarError.accessDenied) {
            try await source.events(from: Self.t0, to: Self.t0.addingTimeInterval(3600))
        }
        #expect(backend.requests == 1)
        #expect(backend.reads == 0)
    }

    @Test("An error raised while asking is rethrown unchanged")
    func promptError() async {
        let backend = FakeBackend(status: .notDetermined, grant: .failure(PromptFailed()))
        let source = EventKitCalendarSource(backend: backend)
        await #expect(throws: PromptFailed.self) {
            try await source.events(from: Self.t0, to: Self.t0.addingTimeInterval(3600))
        }
    }

    @Test("Granting at the prompt returns the events; full access does not prompt")
    func granted() async throws {
        let asking = FakeBackend(status: .notDetermined, grant: .success(true), records: [Self.record("a")])
        #expect(try await EventKitCalendarSource(backend: asking).events(from: Self.t0, to: Self.t0).map(\.id) == ["a"])
        #expect(asking.requests == 1)

        let full = FakeBackend(status: .fullAccess, records: [Self.record("a")])
        #expect(try await EventKitCalendarSource(backend: full).events(from: Self.t0, to: Self.t0).map(\.id) == ["a"])
        #expect(full.requests == 0)
    }

    // MARK: Mapping

    @Test("Events come back sorted by start, then id")
    func sorted() async throws {
        let backend = FakeBackend(status: .fullAccess,
                                  records: [Self.record("c", start: 10), Self.record("b", start: 0), Self.record("a", start: 0)])
        let events = try await EventKitCalendarSource(backend: backend).events(from: Self.t0, to: Self.t0)
        #expect(events.map(\.id) == ["a", "b", "c"])
    }

    @Test("Cancelled events and events the user declined are left out")
    func cancelledAndDeclined() async throws {
        let backend = FakeBackend(status: .fullAccess, records: [
            Self.record("kept"), Self.record("cancelled", cancelled: true), Self.record("declined", declined: true),
        ])
        let events = try await EventKitCalendarSource(backend: backend).events(from: Self.t0, to: Self.t0)
        #expect(events.map(\.id) == ["kept"])
    }

    @Test("Attendees exclude the user and rooms; name, else e-mail local part; organizer included once")
    func attendees() {
        let r = Self.record("a", attendees: [
            Self.person("Alex Kim", "alex@example.com", me: true),
            Self.person("Sam Rivera", "sam@example.com"),
            Self.person(nil, "priya.n@example.com"),
            Self.person("  ", "lee%2Bwork@example.com"),
            Self.person("Room 4.12", "room412@resource.example.com", person: false),
            Self.person(nil, nil),
        ], organizer: Self.person("Sam Rivera", "SAM@example.com"))
        #expect(EventKitCalendarSource.calendarEvent(from: r).attendees == ["Sam Rivera", "priya.n", "lee+work"])
    }

    @Test("An organizer missing from the attendee list is added")
    func organizerAdded() {
        let r = Self.record("a", attendees: [Self.person("Alex", "alex@example.com", me: true)],
                            organizer: Self.person("Jordan Lee", "jordan@example.com"))
        #expect(EventKitCalendarSource.calendarEvent(from: r).attendees == ["Jordan Lee"])
    }

    @Test("The same address under two names counts once (first name kept)")
    func sameAddressTwoNames() {
        let r = Self.record("a", attendees: [Self.person("Sam Rivera", "sam@example.com")],
                            organizer: Self.person("Sam", "Sam@Example.com"))
        #expect(EventKitCalendarSource.calendarEvent(from: r).attendees == ["Sam Rivera"])
    }

    @Test("The user as organizer is not an attendee")
    func meAsOrganizer() {
        let r = Self.record("a", attendees: [Self.person("Sam", "sam@example.com")],
                            organizer: Self.person("Alex", "alex@example.com", me: true))
        #expect(EventKitCalendarSource.calendarEvent(from: r).attendees == ["Sam"])
    }

    @Test("Meeting URL comes from the URL field, location or notes via MeetingLinkExtractor")
    func meetingURL() {
        #expect(EventKitCalendarSource.calendarEvent(from: Self.record("a", url: "https://zoom.us/j/1")).meetingURL
            == URL(string: "https://zoom.us/j/1"))
        #expect(EventKitCalendarSource.calendarEvent(
            from: Self.record("b", location: "Room 1", notes: "Join https://meet.google.com/abc-defg-hij")).meetingURL
            == URL(string: "https://meet.google.com/abc-defg-hij"))
        #expect(EventKitCalendarSource.calendarEvent(from: Self.record("c", url: "https://docs.example.com/x")).meetingURL
            == nil)
    }

    @Test("Determinism: the same records give identical events in any input order")
    func deterministic() async throws {
        let records = [Self.record("b", start: 5, attendees: [Self.person("Sam", "s@x.com")]),
                       Self.record("a", start: 5, notes: "https://zoom.us/j/9"), Self.record("c", start: -5)]
        let one = try await EventKitCalendarSource(backend: FakeBackend(status: .fullAccess, records: records))
            .events(from: Self.t0, to: Self.t0)
        let two = try await EventKitCalendarSource(backend: FakeBackend(status: .fullAccess, records: records.reversed()))
            .events(from: Self.t0, to: Self.t0)
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        #expect(try enc.encode(one) == enc.encode(two))
    }

    @Test("A real EKEvent's own fields are read into the record")
    func readsEKEvent() {
        let store = EKEventStore()
        let e = EKEvent(eventStore: store)
        e.title = "Design review"
        e.startDate = Self.t0
        e.endDate = Self.t0.addingTimeInterval(1800)
        e.location = "https://meet.google.com/abc-defg-hij"
        e.notes = "Agenda"
        e.url = URL(string: "https://docs.example.com/x")
        let r = EventRecord(event: e)
        #expect(r.title == "Design review")
        #expect(r.start == Self.t0 && r.end == Self.t0.addingTimeInterval(1800))
        #expect(r.location == "https://meet.google.com/abc-defg-hij")
        #expect(r.notes == "Agenda" && r.url == URL(string: "https://docs.example.com/x"))
        #expect(r.attendees.isEmpty && r.organizer == nil)
        #expect(!r.isCancelled && !r.currentUserDeclined)
        #expect(!r.id.isEmpty)
    }

    // MARK: Live

    /// Reads the real calendar. Only runs with `MATU_LIVE=1`, and never
    /// triggers the permission prompt: a command-line test process has no
    /// `Info.plist`, and asking without `NSCalendarsFullAccessUsageDescription`
    /// terminates the process.
    @Test("Live: reads today's events, or throws accessDenied when refused",
          .enabled(if: ProcessInfo.processInfo.environment["MATU_LIVE"] == "1",
                   "needs MATU_LIVE=1 and calendar access granted to the test runner"))
    func live() async throws {
        let status = EventKitBackend(store: EKEventStore()).authorization()
        let source = EventKitCalendarSource()
        let now = Date()
        switch status {
        case .notDetermined:
            Issue.record("Calendar access not yet decided for this process; grant it from the app bundle first")
        case .fullAccess:
            let events = try await source.events(from: now.addingTimeInterval(-86_400), to: now.addingTimeInterval(86_400))
            #expect(events == events.sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id })
        case .denied, .restricted, .writeOnly:
            await #expect(throws: CalendarError.accessDenied) {
                try await source.events(from: now, to: now.addingTimeInterval(3600))
            }
        }
    }
}
