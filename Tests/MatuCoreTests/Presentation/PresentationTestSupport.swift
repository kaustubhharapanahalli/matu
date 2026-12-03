import Foundation
@testable import MatuCore

/// Fixed dates and builders for the Presentation tests.
enum P {
    static let utc = TimeZone(identifier: "UTC")!
    static let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// A date from components in `tz`.
    static func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0,
                     tz: TimeZone = utc) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    /// Monday 30 Nov 2026, 15:00 UTC: "now" in most tests.
    static let now = date(2026, 11, 30, 15, 0)

    static func meeting(_ id: String = "m1", title: String = "Advisor sync", at: Date = now,
                        duration: Double = 48 * 60, mode: CaptureMode = .call,
                        status: MeetingStatus = .ready, error: String? = nil,
                        attendees: [String]? = nil, eventID: String? = nil,
                        model: String? = nil) -> Meeting {
        Meeting(id: id, title: title, createdAt: at, duration: duration, mode: mode, status: status,
                errorMessage: error, summaryModel: model, attendees: attendees, calendarEventID: eventID)
    }

    static func summary(actions: [SummaryItem], other: [SummarySection] = []) -> Summary {
        Summary(templateID: "general", overview: "TL;DR",
                sections: other + [SummarySection(title: "Action items", items: actions)],
                filledNotes: [], model: "gemma")
    }
}
