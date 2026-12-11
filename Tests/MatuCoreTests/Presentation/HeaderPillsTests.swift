import Foundation
import Testing
@testable import MatuCore

@Suite("Meeting header pills")
struct HeaderPillsTests {
    @Test("Functional: a summarised call gives date, duration, mode, people, template and model, in that order")
    func full() {
        let m = P.meeting(at: P.date(2026, 11, 30, 14), attendees: ["Sam"], eventID: "e1",
                          model: "google/gemma-4-26b-a4b")
        let pills = MeetingHeaderPills.pills(m, templateName: "General", timeZone: P.utc)
        #expect(pills.map(\.kind) == [.date, .duration, .mode, .people, .template, .model])
        #expect(pills.map(\.text) == ["30 Nov 2026, 14:00", "48 min", "Online call", "Sam", "General",
                                      "gemma-4-26b-a4b"])
        #expect(pills[3].help == "With Sam, from the calendar")
        #expect(pills[4].help == "Summary template")
        #expect(pills[5].help == "Summarised by google/gemma-4-26b-a4b")
    }

    @Test("Guard: a meeting still recording has no duration pill")
    func noDuration() {
        let m = P.meeting(at: P.date(2026, 11, 30, 14), duration: 0, mode: .inPerson, status: .recording)
        let pills = MeetingHeaderPills.pills(m, templateName: nil, timeZone: P.utc)
        #expect(pills.map(\.text) == ["30 Nov 2026, 14:00", "In person"])
    }

    @Test("Guard: blank attendees, template and model are left out, never shown empty")
    func blanks() {
        let m = P.meeting(attendees: ["  ", ""], model: "  ")
        let kinds = MeetingHeaderPills.pills(m, templateName: " ", timeZone: P.utc).map(\.kind)
        #expect(kinds == [.date, .duration, .mode])
    }

    @Test("Guard: more than two people collapse to a count, with every name in the help")
    func manyPeople() {
        let m = P.meeting(attendees: ["Sam", "Ana", "Lee", "Kim"])
        let p = MeetingHeaderPills.pills(m, templateName: nil, timeZone: P.utc).first { $0.kind == .people }!
        #expect(p.text == "Sam and 3 others")
        #expect(p.help == "With Sam, Ana, Lee and Kim")
        let two = P.meeting(attendees: ["Sam", "Ana"])
        #expect(MeetingHeaderPills.pills(two, templateName: nil, timeZone: P.utc)
            .first { $0.kind == .people }?.text == "Sam and Ana")
    }

    @Test("Guard: a model name without a slash, or ending in one, is shown whole")
    func modelNames() {
        func modelText(_ s: String) -> String? {
            MeetingHeaderPills.pills(P.meeting(model: s), templateName: nil, timeZone: P.utc)
                .first { $0.kind == .model }?.text
        }
        #expect(modelText("gemma") == "gemma")
        #expect(modelText("lab/") == "lab/")
    }

    @Test("Determinism: the same meeting gives the same pills")
    func determinism() {
        let m = P.meeting(attendees: ["Sam", "Ana", "Lee"], eventID: "e", model: "a/b")
        let first = MeetingHeaderPills.pills(m, templateName: "1:1", timeZone: P.berlin)
        for _ in 0..<5 { #expect(MeetingHeaderPills.pills(m, templateName: "1:1", timeZone: P.berlin) == first) }
    }
}

@Suite("Calendar callout")
struct CalendarCalloutTests {
    @Test("Not asked yet offers to allow access; the user's click asks macOS")
    func notAsked() {
        let c = CalendarCallout.make(.notAsked)
        #expect(c.leadIn == "Calendar not connected.")
        #expect(c.body == "Allow access to fill in the title and attendees.")
        #expect(c.action == .allowAccess)
        #expect(c.actionTitle == "Allow access")
    }

    @Test("Denied points to System Settings, since macOS will not ask again")
    func denied() {
        let c = CalendarCallout.make(.denied)
        #expect(c.leadIn == "Calendar access is off.")
        #expect(c.body == "Titles and attendees are not filled in.")
        #expect(c.action == .openSystemSettings)
        #expect(c.actionTitle == "Open System Settings")
    }

    @Test("Guard: a read error shows its detail and offers no button; a blank detail gets a plain fallback")
    func failed() {
        let c = CalendarCallout.make(.failed("The calendar store is busy."))
        #expect(c.leadIn == "Calendar could not be read.")
        #expect(c.body == "The calendar store is busy.")
        #expect(c.action == nil && c.actionTitle == nil)
        #expect(CalendarCallout.make(.failed("  ")).body == "Titles and attendees are not filled in.")
    }

    @Test("The menu bar's one-line notice uses a short link title for each action")
    func lineTitles() {
        #expect(CalendarCallout.make(.notAsked).lineActionTitle == "Allow…")
        #expect(CalendarCallout.make(.denied).lineActionTitle == "Settings…")
    }

    @Test("Guard: a read error gets no link in the one-line notice")
    func lineTitleGuard() {
        #expect(CalendarCallout.make(.failed("busy")).lineActionTitle == nil)
        #expect(CalendarCallout.make(.failed("")).lineActionTitle == nil)
    }

    @Test("Determinism: the same state gives the same callout")
    func determinism() {
        for s in [CalendarIssue.notAsked, .denied, .failed("x")] {
            #expect(CalendarCallout.make(s) == CalendarCallout.make(s))
        }
    }
}
