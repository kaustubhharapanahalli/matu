import EventKit
import Foundation
import MatuCore

// MARK: - Plain records read from EventKit

/// What Matu reads from one `EKParticipant`. A plain value so the mapping
/// can be tested without EventKit (participants cannot be constructed in code).
struct ParticipantRecord: Hashable, Sendable {
    var name: String?
    /// Usually `mailto:person@example.com`.
    var url: URL?
    var isCurrentUser: Bool
    /// `false` for rooms and equipment, which are not people on the call.
    var isPerson: Bool
}

/// What Matu reads from one `EKEvent`.
struct EventRecord: Hashable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var url: URL?
    var location: String?
    var notes: String?
    var attendees: [ParticipantRecord]
    var organizer: ParticipantRecord?
    var isCancelled: Bool
    var currentUserDeclined: Bool
}

/// Calendar permission, reduced to what the adapter acts on.
enum CalendarAuthorization: Sendable, Equatable {
    case notDetermined, fullAccess, writeOnly, denied, restricted
}

/// The EventKit calls the adapter makes, behind a seam for tests.
protocol EventStoreBackend: Sendable {
    func authorization() -> CalendarAuthorization
    /// Shows the system prompt. Returns whether full access was granted.
    func requestFullAccess() async throws -> Bool
    /// Events overlapping `[from, to]`, in any order.
    func records(from: Date, to: Date) -> [EventRecord]
}

// MARK: - The adapter

/// Reads events from macOS Calendar with EventKit. Implements `CalendarSource`.
///
/// Needs full calendar access (macOS 14+ model). The first call asks for it if
/// the user has not decided yet. The app's `Info.plist` must contain
/// `NSCalendarsFullAccessUsageDescription`, or macOS terminates the process
/// when access is requested.
///
/// Mapping to `CalendarEvent`:
///
/// - `attendees`: the event's participants and organizer, excluding the
///   current user and rooms or equipment, each shown by name or, when the
///   name is missing, by the local part of the e-mail address. Repeats are
///   dropped; a participant with neither name nor address is skipped.
/// - `meetingURL`: from `MeetingLinkExtractor` over the event's URL field,
///   location and notes.
/// - Cancelled events, and events the user declined, are left out.
/// - Results are sorted by start, then id, as `CalendarSource` promises.
///
/// All-day events are passed through; `CalendarMatcher` is what ignores them.
public final class EventKitCalendarSource: CalendarSource, @unchecked Sendable {
    private let backend: EventStoreBackend

    /// Creates a source that reads the user's calendars through a new
    /// `EKEventStore`.
    public convenience init() {
        self.init(backend: EventKitBackend(store: EKEventStore()))
    }

    init(backend: EventStoreBackend) {
        self.backend = backend
    }

    /// Events overlapping `[from, to]`, in start order.
    ///
    /// - Parameters:
    ///   - from: Start of the range.
    ///   - to: End of the range. A range with `to` before `from` overlaps
    ///     nothing and returns `[]` once access is confirmed.
    /// - Returns: The events, sorted by start then id.
    /// - Throws: `CalendarError.accessDenied` when access is denied,
    ///   restricted, write-only, or refused at the prompt. Never returns an
    ///   empty list in place of that error. Any error EventKit raises while
    ///   asking is rethrown unchanged.
    public func events(from: Date, to: Date) async throws -> [CalendarEvent] {
        try await ensureAccess()
        guard from <= to else { return [] }
        return backend.records(from: from, to: to)
            .filter { !$0.isCancelled && !$0.currentUserDeclined }
            .map(Self.calendarEvent(from:))
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
    }

    private func ensureAccess() async throws {
        switch backend.authorization() {
        case .fullAccess:
            return
        case .notDetermined:
            guard try await backend.requestFullAccess() else { throw CalendarError.accessDenied }
        case .writeOnly, .denied, .restricted:
            throw CalendarError.accessDenied
        }
    }

    // MARK: Mapping (pure)

    static func calendarEvent(from r: EventRecord) -> CalendarEvent {
        CalendarEvent(
            id: r.id,
            title: r.title,
            start: r.start,
            end: r.end,
            attendees: attendeeNames(r),
            meetingURL: MeetingLinkExtractor.meetingURL(eventURL: r.url, location: r.location, notes: r.notes)
        )
    }

    static func attendeeNames(_ r: EventRecord) -> [String] {
        var people = r.attendees
        if let organizer = r.organizer { people.append(organizer) }
        var seenURLs = Set<String>()
        var seenNames = Set<String>()
        var names: [String] = []
        for p in people where !p.isCurrentUser && p.isPerson {
            if let key = p.url?.absoluteString.lowercased() {
                guard seenURLs.insert(key).inserted else { continue }
            }
            guard let name = displayName(p), seenNames.insert(name).inserted else { continue }
            names.append(name)
        }
        return names
    }

    /// The participant's name, else the local part of its e-mail address.
    static func displayName(_ p: ParticipantRecord) -> String? {
        if let name = p.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        guard let url = p.url else { return nil }
        var address = url.absoluteString
        if address.lowercased().hasPrefix("mailto:") { address = String(address.dropFirst("mailto:".count)) }
        address = address.removingPercentEncoding ?? address
        guard let at = address.firstIndex(of: "@") else { return nil }
        let local = address[..<at].trimmingCharacters(in: .whitespacesAndNewlines)
        return local.isEmpty ? nil : local
    }
}

// MARK: - EventKit backend

/// The real backend: one `EKEventStore`.
struct EventKitBackend: EventStoreBackend, @unchecked Sendable {
    let store: EKEventStore

    func authorization() -> CalendarAuthorization {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .fullAccess
        case .notDetermined: return .notDetermined
        case .writeOnly: return .writeOnly
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }

    func requestFullAccess() async throws -> Bool {
        try await store.requestFullAccessToEvents()
    }

    func records(from: Date, to: Date) -> [EventRecord] {
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).map(EventRecord.init(event:))
    }
}

extension EventRecord {
    /// Reads the fields Matu needs from an `EKEvent`.
    init(event e: EKEvent) {
        let me = e.attendees?.first(where: \.isCurrentUser)
        self.init(
            id: e.eventIdentifier ?? e.calendarItemIdentifier,
            title: e.title ?? "",
            start: e.startDate,
            end: e.endDate,
            url: e.url,
            location: e.location,
            notes: e.notes,
            attendees: (e.attendees ?? []).map(ParticipantRecord.init(participant:)),
            organizer: e.organizer.map(ParticipantRecord.init(participant:)),
            isCancelled: e.status == .canceled,
            currentUserDeclined: me?.participantStatus == .declined
        )
    }
}

extension ParticipantRecord {
    init(participant p: EKParticipant) {
        self.init(
            name: p.name,
            url: p.url,
            isCurrentUser: p.isCurrentUser,
            isPerson: p.participantType != .room && p.participantType != .resource
        )
    }
}
