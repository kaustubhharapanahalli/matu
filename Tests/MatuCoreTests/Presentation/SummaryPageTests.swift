import Foundation
import Testing
@testable import MatuCore

@Suite("Summary page (Paper)")
struct SummaryPageTests {
    static func fixtureSummary() throws -> Summary {
        try SummaryParser.parse(try SummaryFixtures.text("model-response.txt"), template: BuiltInTemplates.oneToOne,
                                notes: try SummaryFixtures.notes(), duration: SummaryFixtures.duration,
                                model: "fixture-model")
    }

    @Test("Functional: the fixture summary becomes Overview, People, Action items, notes, topics, then the other sections")
    func fixture() throws {
        let page = SummaryPage.sections(try Self.fixtureSummary(), done: [])
        #expect(page.map(\.label) == ["Overview", "People", "Action items · 4 open", "Your notes, filled out",
                                      "DCRNN gap on the baseline runs", "Spectral gating block and seed count",
                                      "Logistics", "Progress since last time", "Feedback and advice", "Decisions",
                                      "Open questions"])
        #expect(page.map(\.kind) == [.overview, .people, .actions, .notes, .topic, .topic, .topic,
                                     .section, .section, .section, .section])
        #expect(page[0].lines.count == 1 && page[0].lines[0].time == nil)
        #expect(page[0].lines[0].text.hasPrefix("The user reported baseline results"))
        #expect(page[1].lines.map(\.title) == ["Me", "Advisor"])
        #expect(page[1].lines.map(\.text) == ["PhD student", ""])
        let actions = page[2].lines
        #expect(actions.count == 4)
        #expect(actions.allSatisfy { $0.actionKey != nil })
        #expect(actions.map(\.owner) == ["Me", "Me", "Me", "Advisor"])
        #expect(actions.map { SummaryPage.marginLabel($0.time) } == ["01:05", "02:32", "03:47", "03:59"])
        let notes = page[3].lines
        #expect(notes.map(\.time) == [126, 216])
        #expect(notes.map(\.title) == ["how many seeds?", "Mark"])
        #expect(notes.map(\.isMark) == [false, true])
        #expect(notes[0].text.hasPrefix("Only one seed had been run."))
        let topic = page[5]
        #expect(SummaryPage.marginLabel(topic.time) == "01:50")
        #expect(topic.intro.hasPrefix("The new block gives about 1% lower MAE"))
        #expect(topic.lines.map(\.title) == [nil, "Decision"])
        #expect(topic.lines.map { SummaryPage.marginLabel($0.time) } == ["", "02:39"])
    }

    @Test("Ticked action items lower the open count; all ticked says all done")
    func openCount() throws {
        let s = try Self.fixtureSummary()
        let keys = ActionItems.items(in: s).map(\.key)
        #expect(SummaryPage.sections(s, done: [keys[0]])[2].label == "Action items · 3 open")
        #expect(SummaryPage.sections(s, done: Set(keys))[2].label == "Action items · all done")
    }

    @Test("A topic with no summary or points is still shown; no people means no People block")
    func emptyTopic() {
        let s = Summary(templateID: "g", overview: "", topics: [SummaryTopic(title: "Logistics", summary: "")],
                        sections: [], filledNotes: [], model: "m")
        let page = SummaryPage.sections(s, done: [])
        #expect(page.map(\.kind) == [.topic])
        #expect(page[0].label == "Logistics" && page[0].lines.isEmpty && page[0].intro.isEmpty)
    }

    @Test("A summary written before topics existed shows its sections as before")
    func oldSummary() {
        let s = Summary(templateID: "g", overview: "o",
                        sections: [SummarySection(title: "Key points", items: [SummaryItem(text: "k")])],
                        filledNotes: [], model: "m")
        #expect(SummaryPage.sections(s, done: []).map(\.label) == ["Overview", "Key points"])
    }

    @Test("Guard: a blank overview is left out rather than shown empty")
    func blankOverview() {
        let s = Summary(templateID: "g", overview: "  \n", sections: [], filledNotes: [], model: "m")
        #expect(SummaryPage.sections(s, done: []).isEmpty)
    }

    @Test("Guard: no filled notes means no notes section")
    func noNotes() {
        let s = P.summary(actions: [SummaryItem(text: "Do it")])
        #expect(!SummaryPage.sections(s, done: []).contains { $0.kind == .notes })
    }

    @Test("Guard: an empty template section, action items included, is left out rather than shown empty")
    func emptySection() {
        let s = Summary(templateID: "g", overview: "o",
                        sections: [SummarySection(title: "Decisions", items: []),
                                   SummarySection(title: "Risks", items: [SummaryItem(text: "Slip")]),
                                   SummarySection(title: "Action items", items: []),
                                   SummarySection(title: "Open questions", items: [])],
                        filledNotes: [], model: "m")
        let page = SummaryPage.sections(s, done: [])
        #expect(page.map(\.label) == ["Overview", "Risks"])
        #expect(page.allSatisfy { !$0.lines.isEmpty })
    }

    @Test("Guard: hiding an empty section does not shift the keys of later action items")
    func emptySectionKeys() {
        let s = P.summary(actions: [SummaryItem(text: "Rerun")],
                          other: [SummarySection(title: "Decisions", items: [])])
        let keys = SummaryPage.sections(s, done: []).first { $0.kind == .actions }!.lines.compactMap(\.actionKey)
        #expect(keys == ActionItems.items(in: s).map(\.key))
    }

    @Test("Guard: a filled note typed before recording has no margin time")
    func untimedNote() {
        let s = Summary(templateID: "g", overview: "o", sections: [],
                        filledNotes: [FilledNote(note: NoteLine(text: "agenda", time: nil), detail: "d")], model: "m")
        let line = SummaryPage.sections(s, done: [])[1].lines[0]
        #expect(line.time == nil)
        #expect(SummaryPage.marginLabel(line.time) == "")
    }

    @Test("Repeated action texts keep distinct keys, matching ActionItems")
    func repeatedKeys() {
        let s = P.summary(actions: [SummaryItem(text: "Rerun"), SummaryItem(text: "Rerun")])
        let keys = SummaryPage.sections(s, done: []).first { $0.kind == .actions }!.lines.compactMap(\.actionKey)
        #expect(keys == ActionItems.items(in: s).map(\.key))
        #expect(Set(keys).count == 2)
    }

    @Test("Determinism: the same summary gives the same page")
    func determinism() throws {
        let s = try Self.fixtureSummary()
        #expect(SummaryPage.sections(s, done: []) == SummaryPage.sections(s, done: []))
    }
}

@Suite("Page actions")
struct PageActionTests {
    @Test("A ready meeting offers all four, enabled, in order")
    func ready() {
        let a = PageActions.list(hasTranscript: true, hasSummary: true, isProcessing: false)
        #expect(a.map(\.title) == ["Summarise again", "Copy Markdown", "Draft follow-up", "Show in Finder"])
        #expect(a.allSatisfy { $0.disabledReason == nil })
    }

    @Test("Guard: without a summary, copy and draft are disabled with a reason")
    func noSummary() {
        let a = PageActions.list(hasTranscript: true, hasSummary: false, isProcessing: false)
        #expect(a[0].disabledReason == nil)
        #expect(a[1].disabledReason == "There is no summary yet.")
        #expect(a[2].disabledReason == "There is no summary yet.")
        #expect(a[3].disabledReason == nil)
    }

    @Test("Guard: without a transcript, Summarise again is disabled with a reason")
    func noTranscript() {
        let a = PageActions.list(hasTranscript: false, hasSummary: false, isProcessing: false)
        #expect(a[0].disabledReason == "There is no transcript to summarise yet.")
    }

    @Test("Guard: while processing, Summarise again waits")
    func processing() {
        let a = PageActions.list(hasTranscript: true, hasSummary: true, isProcessing: true)
        #expect(a[0].disabledReason == "Matu is still working on this meeting.")
    }

    @Test("Determinism")
    func determinism() {
        #expect(PageActions.list(hasTranscript: true, hasSummary: false, isProcessing: false)
                == PageActions.list(hasTranscript: true, hasSummary: false, isProcessing: false))
    }
}
