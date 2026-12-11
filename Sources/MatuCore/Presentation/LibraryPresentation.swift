import Foundation

// MARK: - Grouping

/// The date groups of the library's sidebar, in display order.
public enum LibraryGroup: Int, CaseIterable, Comparable, Sendable {
    case today
    case yesterday
    case thisWeek
    case earlier

    /// The group heading.
    public var title: String {
        switch self {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .thisWeek: return "This week"
        case .earlier: return "Earlier"
        }
    }

    /// Orders groups as the sidebar shows them, newest first.
    public static func < (a: LibraryGroup, b: LibraryGroup) -> Bool { a.rawValue < b.rawValue }
}

/// One heading of the sidebar and the meetings under it.
public struct LibrarySection: Hashable, Sendable {
    /// The heading.
    public var group: LibraryGroup
    /// The meetings under it, in the order they were given.
    public var meetings: [Meeting]

    /// Creates a section; every parameter sets the property of the same name.
    public init(group: LibraryGroup, meetings: [Meeting]) {
        self.group = group
        self.meetings = meetings
    }
}

/// Sorts meetings into Today / Yesterday / This week / Earlier.
///
/// Days are calendar days in `timeZone`. "This week" is the five days
/// before yesterday, so with yesterday and today it covers the last seven
/// days. A meeting dated after today (a clock that was wrong) counts as
/// Today rather than vanishing.
public struct LibraryGrouper: Sendable {
    /// Source of "now".
    public let clock: any Clock
    /// The zone calendar days are counted in.
    public let timeZone: TimeZone

    /// - Parameters:
    ///   - clock: Source of "now". Inject `FixedClock` in tests.
    ///   - timeZone: The zone days are counted in.
    public init(clock: any Clock, timeZone: TimeZone) {
        self.clock = clock
        self.timeZone = timeZone
    }

    /// The group a meeting date falls in.
    /// - Parameter date: The meeting's `createdAt`.
    /// - Returns: The group.
    public func group(for date: Date) -> LibraryGroup {
        let cal = TimeDisplay.calendar(timeZone)
        let startToday = cal.startOfDay(for: clock.now())
        if date >= startToday { return .today }
        let startYesterday = cal.date(byAdding: .day, value: -1, to: startToday)!
        if date >= startYesterday { return .yesterday }
        let startWeek = cal.date(byAdding: .day, value: -6, to: startToday)!
        if date >= startWeek { return .thisWeek }
        return .earlier
    }

    /// Groups meetings, keeping their order inside each group.
    /// - Parameter meetings: Meetings, normally newest first as the store lists them.
    /// - Returns: Non-empty sections in `LibraryGroup` order.
    public func sections(_ meetings: [Meeting]) -> [LibrarySection] {
        var byGroup: [LibraryGroup: [Meeting]] = [:]
        for m in meetings { byGroup[group(for: m.createdAt), default: []].append(m) }
        return LibraryGroup.allCases.compactMap { g in
            byGroup[g].map { LibrarySection(group: g, meetings: $0) }
        }
    }

    /// The short date shown first in a row: `14:00` for today and
    /// yesterday, the weekday (`Thu`) this week, `12 Nov` earlier this year,
    /// and `12 Nov 2025` for another year.
    /// - Parameter date: The meeting's `createdAt`.
    /// - Returns: The label.
    public func dayLabel(for date: Date) -> String {
        let cal = TimeDisplay.calendar(timeZone)
        switch group(for: date) {
        case .today, .yesterday:
            return TimeDisplay.clockTime(date, timeZone: timeZone)
        case .thisWeek:
            return TimeDisplay.weekdayNames[cal.component(.weekday, from: date) - 1]
        case .earlier:
            let c = cal.dateComponents([.year, .month, .day], from: date)
            let base = "\(c.day!) \(TimeDisplay.monthNames[c.month! - 1])"
            return c.year == cal.component(.year, from: clock.now()) ? base : "\(base) \(c.year!)"
        }
    }

    /// The word beside a meeting in the menu bar's Recent list.
    ///
    /// Why it differs from ``dayLabel(for:)``: the design shows Recent as
    /// "Today", "Summarising…", "Mon", because three rows only need to say
    /// how recent each meeting is and whether it is still being worked on.
    /// A failure says only "Failed"; the reason is too long for the line
    /// and is shown in the library.
    /// - Parameter meeting: A meeting from the library.
    /// - Returns: The work in progress, or else the day.
    public func recentLabel(for meeting: Meeting) -> String {
        switch meeting.status {
        case .recording, .transcribing, .waitingToSummarize, .summarizing:
            return StatusBadge.of(meeting, hasTranscript: false).text
        case .failed:
            return "Failed"
        case .ready:
            switch group(for: meeting.createdAt) {
            case .today: return "Today"
            case .yesterday: return "Yesterday"
            case .thisWeek, .earlier: return dayLabel(for: meeting.createdAt)
            }
        }
    }
}

// MARK: - Status badge

/// The colour family of a status, mapped to real colours by the view.
public enum BadgeTone: String, Sendable, CaseIterable {
    /// Grey: nothing to report.
    case neutral
    /// Blue: work in progress.
    case progress
    /// Green: done.
    case success
    /// Red: failed; the text says why.
    case failure
    /// Red dot: recording now.
    case recording
}

/// The status text and tone shown for a meeting in the library and its header.
public struct StatusBadge: Hashable, Sendable {
    /// The badge text, for example "Ready".
    public var text: String
    /// The colour family.
    public var tone: BadgeTone

    /// Creates a badge; every parameter sets the property of the same name.
    public init(text: String, tone: BadgeTone) {
        self.text = text
        self.tone = tone
    }

    /// The badge for a meeting.
    ///
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - hasTranscript: Whether `transcript.json` exists. A failed meeting
    ///     with a transcript failed while summarising.
    /// - Returns: For example "Summary failed: model server offline". A
    ///   failure without a stored reason says "no reason was recorded"
    ///   rather than showing a bare "Failed".
    public static func of(_ meeting: Meeting, hasTranscript: Bool) -> StatusBadge {
        switch meeting.status {
        case .recording: return StatusBadge(text: "Recording…", tone: .recording)
        case .transcribing: return StatusBadge(text: "Transcribing…", tone: .progress)
        case .waitingToSummarize: return StatusBadge(text: "Waiting to summarise", tone: .neutral)
        case .summarizing: return StatusBadge(text: "Summarising…", tone: .progress)
        case .ready: return StatusBadge(text: "Ready", tone: .success)
        case .failed:
            let reason = meeting.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let why = reason.isEmpty ? "no reason was recorded" : reason
            return StatusBadge(text: (hasTranscript ? "Summary failed: " : "Failed: ") + why, tone: .failure)
        }
    }
}

// MARK: - Rows

/// The second line of a library row.
public enum MeetingRowText {
    /// Short mode name for rows: "Call", "In person", "Imported".
    public static func modeShort(_ mode: CaptureMode) -> String {
        switch mode {
        case .call: return "Call"
        case .inPerson: return "In person"
        case .imported: return "Imported"
        }
    }

    /// "1 open action" / "3 open actions".
    public static func openActions(_ n: Int) -> String {
        n == 1 ? "1 open action" : "\(n) open actions"
    }

    /// Builds the row subtitle.
    ///
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - dayLabel: From `LibraryGrouper.dayLabel(for:)`.
    ///   - hasTranscript: Whether a transcript exists (see `StatusBadge.of`).
    ///   - openActions: Unticked action items; `0` or `nil` adds nothing.
    /// - Returns: `"14:00 · 48 min · 3 open actions"` for a ready call, and
    ///   `"Fri · 58 min · In person"` for a ready room recording,
    ///   `"Mon · Summary failed: model server offline"` for a failed
    ///   one; `"10:30 · Transcribing…"` while in progress.
    public static func subtitle(_ meeting: Meeting, dayLabel: String, hasTranscript: Bool,
                                openActions: Int?) -> String {
        var parts = [dayLabel]
        if meeting.status == .ready {
            parts.append(TimeDisplay.minutes(meeting.duration))
            // A call is the usual kind, so the design names only the others.
            if meeting.mode != .call { parts.append(modeShort(meeting.mode)) }
            if let n = openActions, n > 0 { parts.append(Self.openActions(n)) }
        } else {
            parts.append(StatusBadge.of(meeting, hasTranscript: hasTranscript).text)
        }
        return parts.joined(separator: " · ")
    }

    /// A problem folder as one line: `"<folder>: <reason>"`.
    public static func problem(_ p: StoreProblem) -> String {
        "\(p.folderName): \(p.error.description)"
    }
}

// MARK: - Filter

/// The sidebar filter: All / Calls / In person / Open actions.
public enum LibraryFilter: String, CaseIterable, Sendable {
    // The design's order: All, Open actions, Calls, then In person.
    case all, openActions, calls, inPerson

    /// The filter's name as the sidebar shows it.
    public var label: String {
        switch self {
        case .all: return "All"
        case .calls: return "Calls"
        case .inPerson: return "In person"
        case .openActions: return "Open actions"
        }
    }

    /// Whether a meeting passes the filter.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - openActions: Its unticked action items.
    /// - Returns: `true` to show it. Imported meetings show only under All.
    public func includes(_ meeting: Meeting, openActions: Int) -> Bool {
        switch self {
        case .all: return true
        case .calls: return meeting.mode == .call
        case .inPerson: return meeting.mode == .inPerson
        case .openActions: return openActions > 0
        }
    }
}

// MARK: - Header

/// The metadata line under a meeting's title.
public enum MeetingHeaderText {
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - templateName: Display name of its template, if known.
    ///   - timeZone: Zone for the date.
    /// - Returns: For example `"30 Nov 2026, 14:00 · 48 min · Online call ·
    ///   with Sam (from calendar) · General template · summarised by gemma"`.
    ///   Parts that are unknown are left out, never guessed.
    public static func line(_ meeting: Meeting, templateName: String?, timeZone: TimeZone) -> String {
        var parts = [TimeDisplay.dateTime(meeting.createdAt, timeZone: timeZone)]
        if meeting.status == .ready || meeting.duration > 0 {
            parts.append(TimeDisplay.minutes(meeting.duration))
        }
        parts.append(meeting.mode.label)
        if let people = meeting.attendees, !people.isEmpty {
            parts.append("with \(ConsentMessage.joinNames(people))"
                + (meeting.calendarEventID != nil ? " (from calendar)" : ""))
        }
        if let templateName { parts.append("\(templateName) template") }
        if let model = meeting.summaryModel, !model.isEmpty { parts.append("summarised by \(model)") }
        return parts.joined(separator: " · ")
    }

    /// The quiet line under the title on the meeting page.
    ///
    /// Why it is shorter than ``line(_:templateName:timeZone:)``: the people
    /// have their own panel below it and the model name sits in the
    /// Summarise again menu, so neither is repeated here.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - templateName: Display name of its template; blank is left out.
    ///   - timeZone: Zone for the date.
    /// - Returns: For example `"30 Nov 2026, 14:00 · 48 min · Online call · General"`.
    public static func pageLine(_ meeting: Meeting, templateName: String?, timeZone: TimeZone) -> String {
        var parts = [TimeDisplay.dateTime(meeting.createdAt, timeZone: timeZone)]
        if meeting.status == .ready || meeting.duration > 0 {
            parts.append(TimeDisplay.minutes(meeting.duration))
        }
        parts.append(meeting.mode.label)
        if let t = templateName?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { parts.append(t) }
        return parts.joined(separator: " · ")
    }
}
