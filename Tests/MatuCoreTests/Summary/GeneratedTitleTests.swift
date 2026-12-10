import Foundation
import Testing
@testable import MatuCore

@Suite("Generated meeting title")
struct GeneratedTitleTests {
    func meeting(_ title: String, calendar: String? = nil) -> Meeting {
        Meeting(title: title, mode: .call, status: .summarizing, calendarEventID: calendar)
    }

    @Test("A placeholder title takes the model's title",
          arguments: ["Meeting", "Call", "Zoom call", "Microsoft Teams call",
                      "Call — 9 Dec 2026 at 14:00", "Meeting — 9 Dec 2026 at 14:00", "  Meeting  "])
    func placeholder(title: String) {
        #expect(Meeting.titleAfterSummary(meeting(title), generated: "Baselines and the deadline") == "Baselines and the deadline")
    }

    @Test("Guard: a title the user or the calendar gave is kept",
          arguments: ["Advisor sync", "Design call review", "Meetings with Sam", "Call Sam back"])
    func userTitle(title: String) {
        #expect(Meeting.titleAfterSummary(meeting(title), generated: "Other") == title)
    }

    @Test("Guard: a meeting from the calendar keeps its title even when it reads like a placeholder")
    func calendar() {
        #expect(Meeting.titleAfterSummary(meeting("Meeting", calendar: "e1"), generated: "X")
                == "Meeting")
    }

    @Test("Summarise again also replaces a placeholder, so older meetings get a real title")
    func again() {
        #expect(Meeting.titleAfterSummary(meeting("Zoom call"), generated: "X") == "X")
    }

    @Test("Guard: a blank generated title keeps the placeholder")
    func blank() {
        #expect(Meeting.titleAfterSummary(meeting("Call"), generated: "  \n") == "Call")
    }

    @Test("Determinism")
    func determinism() {
        let m = meeting("Call")
        #expect(Meeting.titleAfterSummary(m, generated: "T")
                == Meeting.titleAfterSummary(m, generated: "T"))
    }
}
