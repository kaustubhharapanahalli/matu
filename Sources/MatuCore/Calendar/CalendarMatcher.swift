import Foundation

/// What the recorder pre-fills from the calendar event it matched.
public struct CalendarMatch: Codable, Hashable, Sendable {
    /// The event the user is most likely recording.
    public var event: CalendarEvent
    /// The event title with leading and trailing whitespace removed. May be
    /// empty for an untitled event; the caller then uses
    /// `Meeting.defaultTitle(for:mode:)`.
    public var suggestedTitle: String
    /// The other attendees' names: trimmed, without blanks or repeats, in the
    /// event's order.
    public var attendees: [String]
    /// The summary template suggested by the title, or the default template.
    public var templateID: String
    /// The single other attendee's name in a one-to-one meeting, used in
    /// place of the "Others" speaker label. `nil` unless there is exactly one
    /// other attendee.
    public var othersName: String?

    /// Creates a match from its parts; every parameter sets the property of the same name.
    public init(event: CalendarEvent, suggestedTitle: String, attendees: [String],
                templateID: String, othersName: String?) {
        self.event = event
        self.suggestedTitle = suggestedTitle
        self.attendees = attendees
        self.templateID = templateID
        self.othersName = othersName
    }
}

/// Picks the calendar event a recording belongs to, and derives its title,
/// attendees and summary template.
///
/// ## Which events are candidates
///
/// An event is a candidate at time `at` when any of these holds (all bounds
/// inclusive):
///
/// - it is in progress: `start <= at <= end`;
/// - it starts within the next ``leadTime`` (10 minutes): people often start
///   recording a few minutes early;
/// - it ended within the last ``trailTime`` (5 minutes): meetings overrun, and
///   recording is sometimes started just after the scheduled end.
///
/// All-day events are never candidates (see ``isAllDay(_:)``), and neither is
/// an event whose end is before its start.
///
/// ## Which candidate wins
///
/// Candidates are ranked by, in order:
///
/// 1. In call mode only: having a `meetingURL` (an online call is being
///    recorded, so the event with a join link is the likelier one).
/// 2. The smallest distance between the event's start and `at`.
/// 3. The event `id`, in ascending order, so the result never depends on the
///    order the calendar returned the events in.
///
/// The matcher is pure: it reads no clock, and the same events, time and mode
/// always give the same match.
public struct CalendarMatcher: Sendable {
    /// How far ahead of an event's start a recording still matches it: 10 min.
    public static let leadTime: TimeInterval = 10 * 60
    /// How long after an event's end a recording still matches it: 5 min.
    public static let trailTime: TimeInterval = 5 * 60
    /// Events at least this long are treated as all-day: 20 h.
    public static let allDayMinimum: TimeInterval = 20 * 60 * 60

    /// Templates to choose from, in priority order.
    public var templates: [SummaryTemplate]
    /// Used when no template's keywords appear in the event title.
    public var defaultTemplateID: String

    /// Creates a matcher.
    ///
    /// - Parameters:
    ///   - templates: Summary templates in priority order; the first whose
    ///     keywords appear in the title is chosen.
    ///   - defaultTemplateID: Template used when none matches. Not checked
    ///     against `templates`, so it may name a built-in template.
    public init(templates: [SummaryTemplate], defaultTemplateID: String) {
        self.templates = templates
        self.defaultTemplateID = defaultTemplateID
    }

    /// Finds the event the user is most likely recording.
    ///
    /// - Parameters:
    ///   - events: Events around `at`, in any order.
    ///   - at: The moment recording starts.
    ///   - mode: How the meeting is captured; call mode prefers events with a
    ///     join link.
    /// - Returns: The match, or `nil` when no event is a candidate.
    ///
    /// ```swift
    /// let matcher = CalendarMatcher(templates: templates, defaultTemplateID: "general")
    /// if let m = matcher.match(events: todays, at: clock.now(), mode: .call) {
    ///     title = m.suggestedTitle
    /// }
    /// ```
    public func match(events: [CalendarEvent], at: Date, mode: CaptureMode) -> CalendarMatch? {
        let candidates = events.filter { isCandidate($0, at: at) }
        guard let best = candidates.min(by: { ranks($0, before: $1, at: at, mode: mode) }) else {
            return nil
        }
        let title = best.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let attendees = ConsentMessage.cleanNames(best.attendees)
        return CalendarMatch(
            event: best,
            suggestedTitle: title,
            attendees: attendees,
            templateID: templateID(forTitle: title),
            othersName: attendees.count == 1 ? attendees[0] : nil
        )
    }

    /// The template suggested by an event title.
    ///
    /// The title is lower-cased and split into words at every character that
    /// is not a letter or digit. A keyword matches when its own words appear
    /// consecutively in the title, so `"1:1"` matches "Sam / Alex 1:1", and
    /// `"standup"` matches "Team Standup" and "standup-notes" but not
    /// "standups". Keywords with no letters or digits never match.
    ///
    /// - Parameter title: The event title.
    /// - Returns: The first template (in `templates` order) with a matching
    ///   keyword, else `defaultTemplateID`.
    public func templateID(forTitle title: String) -> String {
        let words = Self.words(title)
        for template in templates {
            for keyword in template.titleKeywords {
                let k = Self.words(keyword)
                if !k.isEmpty, Self.contains(words, k) { return template.id }
            }
        }
        return defaultTemplateID
    }

    /// Whether an event is treated as all-day and so never matched.
    ///
    /// All-day means lasting at least 20 hours. This also covers the other
    /// usual definition, "starts at midnight and lasts a whole number of
    /// days": any non-zero whole number of days is at least 24 hours. The
    /// 20-hour floor additionally catches EventKit all-day events that end at
    /// 23:59:59 and days shortened to 23 hours by daylight saving, without
    /// needing a time zone.
    ///
    /// - Parameter event: The event to classify.
    /// - Returns: `true` for an all-day event.
    public static func isAllDay(_ event: CalendarEvent) -> Bool {
        event.end.timeIntervalSince(event.start) >= allDayMinimum
    }

    // MARK: - Private

    private func isCandidate(_ e: CalendarEvent, at: Date) -> Bool {
        guard e.end >= e.start, !Self.isAllDay(e) else { return false }
        return e.start.addingTimeInterval(-Self.leadTime) <= at
            && at <= e.end.addingTimeInterval(Self.trailTime)
    }

    /// Strict "a ranks before b" ordering; total because ids break ties.
    private func ranks(_ a: CalendarEvent, before b: CalendarEvent, at: Date, mode: CaptureMode) -> Bool {
        if mode == .call {
            let aLink = a.meetingURL != nil, bLink = b.meetingURL != nil
            if aLink != bLink { return aLink }
        }
        let da = abs(a.start.timeIntervalSince(at)), db = abs(b.start.timeIntervalSince(at))
        if da != db { return da < db }
        return a.id < b.id
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map(String.init)
    }

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        for i in 0...(haystack.count - needle.count) where Array(haystack[i..<(i + needle.count)]) == needle {
            return true
        }
        return false
    }
}
