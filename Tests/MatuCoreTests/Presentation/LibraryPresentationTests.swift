import Foundation
import Testing
@testable import MatuCore

/// Unit tests for the library's view logic.
@Suite("Library presentation")
struct LibraryPresentationTests {
    let grouper = LibraryGrouper(clock: FixedClock(P.now), timeZone: P.utc)

    @Test("Groups by calendar day: today, yesterday, the five days before, earlier")
    func groups() {
        #expect(grouper.group(for: P.date(2026, 11, 30, 0, 0)) == .today)
        #expect(grouper.group(for: P.date(2026, 11, 29, 23, 59)) == .yesterday)
        #expect(grouper.group(for: P.date(2026, 11, 29, 0, 0)) == .yesterday)
        #expect(grouper.group(for: P.date(2026, 11, 28, 23, 0)) == .thisWeek)
        #expect(grouper.group(for: P.date(2026, 11, 24, 0, 0)) == .thisWeek)
        #expect(grouper.group(for: P.date(2026, 11, 23, 23, 59)) == .earlier)
    }

    @Test("Guard: a meeting dated in the future counts as Today, never vanishes")
    func futureIsToday() {
        #expect(grouper.group(for: P.date(2026, 12, 3)) == .today)
    }

    @Test("Days are counted in the injected time zone")
    func timeZoneMatters() {
        // 23:30 UTC on 29 Nov is 00:30 on 30 Nov in Berlin.
        let d = P.date(2026, 11, 29, 23, 30)
        #expect(grouper.group(for: d) == .yesterday)
        let berlin = LibraryGrouper(clock: FixedClock(P.now), timeZone: P.berlin)
        #expect(berlin.group(for: d) == .today)
    }

    @Test("Sections are in group order, skip empty groups, keep input order")
    func sections() {
        let a = P.meeting("a", at: P.date(2026, 11, 30, 14))
        let b = P.meeting("b", at: P.date(2026, 11, 1))
        let c = P.meeting("c", at: P.date(2026, 11, 30, 9))
        let s = grouper.sections([a, b, c])
        #expect(s.map(\.group) == [.today, .earlier])
        #expect(s[0].meetings.map(\.id) == ["a", "c"])
        #expect(s.map(\.group.title) == ["Today", "Earlier"])
        #expect(grouper.sections([]).isEmpty)
    }

    @Test("Day labels: time for today and yesterday, weekday this week, date earlier")
    func dayLabels() {
        #expect(grouper.dayLabel(for: P.date(2026, 11, 30, 14, 0)) == "14:00")
        #expect(grouper.dayLabel(for: P.date(2026, 11, 29, 9, 5)) == "09:05")
        #expect(grouper.dayLabel(for: P.date(2026, 11, 26, 10)) == "Thu")
        #expect(grouper.dayLabel(for: P.date(2026, 11, 12, 10)) == "12 Nov")
        #expect(grouper.dayLabel(for: P.date(2025, 11, 12, 10)) == "12 Nov 2025")
    }

    @Test("Recent list labels: work in progress first, then Today, Yesterday, weekday, date")
    func recentLabels() {
        #expect(grouper.recentLabel(for: P.meeting(at: P.date(2026, 11, 30, 14))) == "Today")
        #expect(grouper.recentLabel(for: P.meeting(at: P.date(2026, 11, 29, 9))) == "Yesterday")
        #expect(grouper.recentLabel(for: P.meeting(at: P.date(2026, 11, 26, 10))) == "Thu")
        #expect(grouper.recentLabel(for: P.meeting(at: P.date(2026, 11, 12, 10))) == "12 Nov")
        #expect(grouper.recentLabel(for: P.meeting(status: .summarizing)) == "Summarising…")
        #expect(grouper.recentLabel(for: P.meeting(status: .transcribing)) == "Transcribing…")
        #expect(grouper.recentLabel(for: P.meeting(status: .recording)) == "Recording…")
        #expect(grouper.recentLabel(for: P.meeting(status: .waitingToSummarize)) == "Waiting to summarise")
    }

    @Test("Guard: a failed meeting in Recent says Failed, never the long error text")
    func recentFailedIsShort() {
        let failed = P.meeting(status: .failed, error: "model server offline at http://localhost:11434")
        #expect(grouper.recentLabel(for: failed) == "Failed")
    }

    @Test("Recent labels are deterministic")
    func recentDeterministic() {
        let m = P.meeting(at: P.date(2026, 11, 26, 10))
        #expect(grouper.recentLabel(for: m) == grouper.recentLabel(for: m))
    }

    @Test("Status badges for every status")
    func badges() {
        #expect(StatusBadge.of(P.meeting(status: .recording), hasTranscript: false)
            == StatusBadge(text: "Recording…", tone: .recording))
        #expect(StatusBadge.of(P.meeting(status: .transcribing), hasTranscript: false).text == "Transcribing…")
        #expect(StatusBadge.of(P.meeting(status: .summarizing), hasTranscript: true).tone == .progress)
        #expect(StatusBadge.of(P.meeting(status: .waitingToSummarize), hasTranscript: true)
            == StatusBadge(text: "Waiting to summarise", tone: .neutral))
        #expect(StatusBadge.of(P.meeting(status: .ready), hasTranscript: true)
            == StatusBadge(text: "Ready", tone: .success))
        let failed = P.meeting(status: .failed, error: "model server offline")
        #expect(StatusBadge.of(failed, hasTranscript: true).text == "Summary failed: model server offline")
        #expect(StatusBadge.of(failed, hasTranscript: false).text == "Failed: model server offline")
        #expect(StatusBadge.of(failed, hasTranscript: false).tone == .failure)
    }

    @Test("Guard: a failure with no stored reason says so instead of a bare 'Failed'",
          arguments: [nil, "", "  \n"] as [String?])
    func failedWithoutReason(reason: String?) {
        let m = P.meeting(status: .failed, error: reason)
        #expect(StatusBadge.of(m, hasTranscript: false).text == "Failed: no reason was recorded")
    }

    @Test("Row subtitles match the design")
    func subtitles() {
        let ready = P.meeting()
        #expect(MeetingRowText.subtitle(ready, dayLabel: "14:00", hasTranscript: true, openActions: 3)
            == "14:00 · 48 min · 3 open actions")
        #expect(MeetingRowText.subtitle(ready, dayLabel: "14:00", hasTranscript: true, openActions: 1)
            == "14:00 · 48 min · 1 open action")
        #expect(MeetingRowText.subtitle(ready, dayLabel: "14:00", hasTranscript: true, openActions: 0)
            == "14:00 · 48 min")
        // A call is the usual kind, so only the others are named, as in the design.
        #expect(MeetingRowText.subtitle(P.meeting(mode: .inPerson), dayLabel: "Fri", hasTranscript: true,
                                        openActions: 0) == "Fri · 48 min · In person")
        let failed = P.meeting(status: .failed, error: "model server offline")
        #expect(MeetingRowText.subtitle(failed, dayLabel: "Mon", hasTranscript: true, openActions: nil)
            == "Mon · Summary failed: model server offline")
        #expect(MeetingRowText.subtitle(P.meeting(mode: .inPerson, status: .transcribing), dayLabel: "10:30",
                                        hasTranscript: false, openActions: nil) == "10:30 · Transcribing…")
        #expect(MeetingRowText.modeShort(.imported) == "Imported")
    }

    @Test("The filters come in the design's order")
    func filterOrder() {
        #expect(LibraryFilter.allCases == [.all, .openActions, .calls, .inPerson])
    }

    @Test("Problem folders read as folder plus reason")
    func problems() {
        let p = StoreProblem(folderName: "broken", error: .notFound(id: "broken"))
        #expect(MeetingRowText.problem(p).hasPrefix("broken: "))
        #expect(MeetingRowText.problem(p).count > "broken: ".count)
    }

    @Test("Filters")
    func filters() {
        let call = P.meeting(mode: .call), person = P.meeting(mode: .inPerson), imp = P.meeting(mode: .imported)
        #expect(LibraryFilter.allCases.map(\.label) == ["All", "Open actions", "Calls", "In person"])
        #expect([call, person, imp].filter { LibraryFilter.all.includes($0, openActions: 0) }.count == 3)
        #expect(LibraryFilter.calls.includes(call, openActions: 0))
        #expect(!LibraryFilter.calls.includes(imp, openActions: 0))
        #expect(LibraryFilter.inPerson.includes(person, openActions: 0))
        #expect(!LibraryFilter.openActions.includes(call, openActions: 0))
        #expect(LibraryFilter.openActions.includes(imp, openActions: 2))
    }

    @Test("Header line names only what is known")
    func header() {
        let m = P.meeting(at: P.date(2026, 11, 30, 14), attendees: ["Sam"], eventID: "e1", model: "gemma")
        #expect(MeetingHeaderText.line(m, templateName: "General", timeZone: P.utc)
            == "30 Nov 2026, 14:00 · 48 min · Online call · with Sam (from calendar) · General template · summarised by gemma")
        let bare = P.meeting(at: P.date(2026, 11, 30, 14), duration: 0, mode: .inPerson, status: .recording)
        #expect(MeetingHeaderText.line(bare, templateName: nil, timeZone: P.utc) == "30 Nov 2026, 14:00 · In person")
    }

    @Test("Determinism: the same inputs give the same sections and labels")
    func determinism() {
        let ms = (0..<20).map { P.meeting("m\($0)", at: P.now.addingTimeInterval(Double(-$0) * 43_200)) }
        let first = grouper.sections(ms)
        for _ in 0..<5 {
            #expect(grouper.sections(ms) == first)
            #expect(ms.map { grouper.dayLabel(for: $0.createdAt) } == ms.map { grouper.dayLabel(for: $0.createdAt) })
        }
    }
}

@Suite("Time display")
struct TimeDisplayTests {
    @Test("Timer text")
    func elapsed() {
        #expect(TimeDisplay.elapsed(0) == "00:00")
        #expect(TimeDisplay.elapsed(23 * 60 + 41) == "23:41")
        #expect(TimeDisplay.elapsed(3600 + 62) == "1:01:02")
    }

    @Test("Guard: negative time shows 00:00 and non-finite shows --:--")
    func elapsedGuards() {
        #expect(TimeDisplay.elapsed(-5) == "00:00")
        #expect(TimeDisplay.elapsed(.nan) == "--:--")
        #expect(TimeDisplay.elapsed(.infinity) == "--:--")
    }

    @Test("Minutes")
    func minutes() {
        #expect(TimeDisplay.minutes(48 * 60 + 12) == "48 min")
        #expect(TimeDisplay.minutes(89) == "1 min")
        #expect(TimeDisplay.minutes(29) == "under 1 min")
    }

    @Test("Guard: an impossible length is reported, not invented", arguments: [-1.0, .nan, .infinity])
    func minutesGuard(v: Double) {
        #expect(TimeDisplay.minutes(v) == "length unknown")
    }

    @Test("Relative start")
    func relative() {
        let now = P.now
        #expect(TimeDisplay.relativeStart(now.addingTimeInterval(90), now: now) == "starts in 2 min")
        #expect(TimeDisplay.relativeStart(now.addingTimeInterval(20), now: now) == "starting now")
        #expect(TimeDisplay.relativeStart(now.addingTimeInterval(-25), now: now) == "starting now")
        #expect(TimeDisplay.relativeStart(now.addingTimeInterval(-45), now: now) == "started 1 min ago")
        #expect(TimeDisplay.relativeStart(now.addingTimeInterval(-330), now: now) == "started 5 min ago")
    }

    @Test("Clock and date in the given zone")
    func clock() {
        let d = P.date(2026, 11, 30, 13, 0)
        #expect(TimeDisplay.clockTime(d, timeZone: P.utc) == "13:00")
        #expect(TimeDisplay.clockTime(d, timeZone: P.berlin) == "14:00")
        #expect(TimeDisplay.dateTime(d, timeZone: P.berlin) == "30 Nov 2026, 14:00")
    }
}

@Suite("Action items")
struct ActionItemsTests {
    @Test("Finds items in action sections only, with stable keys for repeats")
    func items() {
        let s = P.summary(actions: [SummaryItem(text: "Send the  draft", time: 60, owner: "Me"),
                                    SummaryItem(text: "send the draft"),
                                    SummaryItem(text: "Book room")],
                          other: [SummarySection(title: "Decisions", items: [SummaryItem(text: "Ship it")])])
        let items = ActionItems.items(in: s)
        #expect(items.map(\.key) == ["send the draft", "send the draft#2", "book room"])
        #expect(items[0].owner == "Me" && items[0].time == 60)
        #expect(ActionItems.isActionSection(" Next  Steps "))
        #expect(!ActionItems.isActionSection("Decisions"))
    }

    @Test("Open count and checklist honour ticks")
    func ticks() {
        let s = P.summary(actions: [SummaryItem(text: "A", owner: "Sam"), SummaryItem(text: "B")])
        let items = ActionItems.items(in: s)
        #expect(ActionItems.openCount(s, done: ["a"]) == 1)
        #expect(ActionItems.checklist(items, done: ["a"]) == "- [x] A (Sam)\n- [ ] B\n")
        #expect(ActionItems.checklist([], done: []) == "")
    }

    @Test("Guard: no summary means zero open actions")
    func noSummary() {
        #expect(ActionItems.openCount(nil, done: []) == 0)
    }

    @Test("Determinism: keys do not change between calls")
    func determinism() {
        let s = P.summary(actions: (0..<10).map { SummaryItem(text: "Item \($0 % 3)") })
        #expect(ActionItems.items(in: s) == ActionItems.items(in: s))
    }
}
