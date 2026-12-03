import Foundation
import Testing
@testable import MatuCore

/// Tests for `summary.md` rendering.
@Suite("SummaryRenderer")
struct SummaryRendererTests {
    let summary = Summary(
        templateID: "t",
        overview: "Planned the reruns.",
        sections: [
            SummarySection(title: "Decisions", items: [SummaryItem(text: "Use five seeds", time: 159)]),
            SummarySection(title: "Action items", items: [
                SummaryItem(text: "Send the method draft", time: 3725, owner: "Me"),
                SummaryItem(text: "Ask Priya to review", owner: "Advisor"),
            ]),
            SummarySection(title: "Open questions", items: []),
        ],
        filledNotes: [
            FilledNote(note: NoteLine(text: "how many seeds?", time: 126), detail: "Only one seed so far."),
            FilledNote(note: NoteLine(text: "", time: 216, isMark: true), detail: ""),
            FilledNote(note: NoteLine(text: "agenda", time: nil), detail: "Line one.\nLine two."),
        ],
        model: "m1")

    @Test("renders title, overview, timed and owned items, empty sections, filled notes and provenance")
    func full() {
        #expect(SummaryRenderer.markdown(summary, title: "Advisor sync") == """
            # Advisor sync

            Planned the reruns.

            ## Decisions

            - [02:39] Use five seeds

            ## Action items

            - [1:02:05] Send the method draft (owner: Me)
            - Ask Priya to review (owner: Advisor)

            ## Open questions

            _None._

            ## Your notes, filled out

            - [02:06] how many seeds?
              Only one seed so far.
            - ◆ [03:36] Mark
              _Nothing found in the transcript._
            - agenda
              Line one.
              Line two.

            ---

            _Summarised by m1._

            """)
    }

    @Test("the notes section is left out when there are no notes, and an empty overview is skipped")
    func minimal() {
        let s = Summary(templateID: "t", overview: " ", sections: [SummarySection(title: "Decisions", items: [])],
                        filledNotes: [], model: "m1")
        #expect(SummaryRenderer.markdown(s, title: "T") == "# T\n\n## Decisions\n\n_None._\n\n---\n\n_Summarised by m1._\n")
    }

    @Test("line breaks inside an item stay inside its bullet")
    func multilineItem() {
        let s = Summary(templateID: "t", overview: "", sections: [
            SummarySection(title: "Decisions", items: [SummaryItem(text: "One\ntwo")])], filledNotes: [], model: "m")
        #expect(SummaryRenderer.markdown(s, title: "T").contains("- One two\n"))
    }

    @Test("rendering twice gives identical text")
    func deterministic() {
        #expect(SummaryRenderer.markdown(summary, title: "X") == SummaryRenderer.markdown(summary, title: "X"))
    }
}
