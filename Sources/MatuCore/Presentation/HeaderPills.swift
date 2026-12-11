import Foundation

/// One quiet pill in the row under a meeting's title.
public struct HeaderPill: Hashable, Sendable {
    /// What the pill says, so the view can pick an icon or order.
    public enum Kind: Hashable, Sendable { case date, duration, mode, people, template, model }
    /// What the pill shows.
    public var kind: Kind
    /// The short text inside the pill.
    public var text: String
    /// The longer form, shown as the pill's tooltip; `nil` when the text says it all.
    public var help: String?

    /// Creates a pill; every parameter sets the property of the same name.
    public init(kind: Kind, text: String, help: String? = nil) {
        self.kind = kind
        self.text = text
        self.help = help
    }
}

/// The metadata under a meeting's title as a row of pills, replacing the
/// long dotted line (`MeetingHeaderText`) on screen.
public enum MeetingHeaderPills {
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - templateName: Display name of its template, if known.
    ///   - timeZone: Zone for the date.
    /// - Returns: Date and time, duration, call or in person, people, template
    ///   and model, in that order. A part that is unknown or blank is left out,
    ///   never shown empty. More than two people collapse to "Sam and 3 others";
    ///   the model shows the part after its last slash, with the full name as help.
    public static func pills(_ meeting: Meeting, templateName: String?, timeZone: TimeZone) -> [HeaderPill] {
        var out = [HeaderPill(kind: .date, text: TimeDisplay.dateTime(meeting.createdAt, timeZone: timeZone))]
        if meeting.status == .ready || meeting.duration > 0 {
            out.append(HeaderPill(kind: .duration, text: TimeDisplay.minutes(meeting.duration)))
        }
        out.append(HeaderPill(kind: .mode, text: meeting.mode.label))
        let people = ConsentMessage.cleanNames(meeting.attendees ?? [])
        if !people.isEmpty {
            let text = people.count <= 2 ? ConsentMessage.joinNames(people)
                : "\(people[0]) and \(people.count - 1) others"
            let help = "With \(ConsentMessage.joinNames(people))"
                + (meeting.calendarEventID != nil ? ", from the calendar" : "")
            out.append(HeaderPill(kind: .people, text: text, help: help))
        }
        if let t = templateName?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
            out.append(HeaderPill(kind: .template, text: t, help: "Summary template"))
        }
        if let model = meeting.summaryModel?.trimmingCharacters(in: .whitespaces), !model.isEmpty {
            let tail = model.split(separator: "/").last.map(String.init) ?? model
            let short = model.hasSuffix("/") ? model : tail
            out.append(HeaderPill(kind: .model, text: short, help: "Summarised by \(model)"))
        }
        return out
    }
}

/// Why the calendar cannot fill in the recorder, as the app reads it.
public enum CalendarIssue: Hashable, Sendable {
    /// macOS has not asked the user yet.
    case notAsked
    /// The user said no, or a policy blocks it.
    case denied
    /// Access is allowed but reading failed; the detail says why.
    case failed(String)
}

/// The short callout the recorder shows when the calendar is not connected.
public struct CalendarCallout: Hashable, Sendable {
    /// What the callout's button does. The user clicks it; nothing asks on its own.
    public enum Action: Hashable, Sendable {
        /// Ask macOS for calendar access (the Settings "Allow calendar access" flow).
        case allowAccess
        /// Open System Settings › Privacy & Security › Calendars.
        case openSystemSettings
    }

    /// The bold lead-in that names the problem.
    public var leadIn: String
    /// One sentence on what it means.
    public var body: String
    /// What the button does, or `nil` for no button.
    public var action: Action?
    /// The button's title, or `nil` when there is no button.
    public var actionTitle: String? {
        switch action {
        case .allowAccess: return "Allow access"
        case .openSystemSettings: return "Open System Settings"
        case nil: return nil
        }
    }

    /// The link title in the menu bar's one-line notice, or `nil` for no link.
    ///
    /// Why: the menu bar shows the calendar as one line below the record
    /// buttons, which has room for a short link but not a full button.
    public var lineActionTitle: String? {
        switch action {
        case .allowAccess: return "Allow…"
        case .openSystemSettings: return "Settings…"
        case nil: return nil
        }
    }

    static let notFilled = "Titles and attendees are not filled in."

    /// - Parameter issue: Why the calendar is not connected.
    /// - Returns: Its callout. A read error with a blank detail falls back to a plain sentence.
    public static func make(_ issue: CalendarIssue) -> CalendarCallout {
        switch issue {
        case .notAsked:
            return CalendarCallout(leadIn: "Calendar not connected.",
                                   body: "Allow access to fill in the title and attendees.", action: .allowAccess)
        case .denied:
            return CalendarCallout(leadIn: "Calendar access is off.", body: notFilled, action: .openSystemSettings)
        case .failed(let detail):
            let d = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return CalendarCallout(leadIn: "Calendar could not be read.", body: d.isEmpty ? notFilled : d, action: nil)
        }
    }
}
