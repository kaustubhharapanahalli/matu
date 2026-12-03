import Foundation
import Testing
@testable import MatuCore

/// Tests for parsing and validating model output.
@Suite("SummaryParser")
struct SummaryParserTests {
    let template = SummaryTemplate(id: "t", name: "Test", sections: ["Decisions", "Action items"])
    let notes = [NoteLine(text: "seeds?", time: 126), NoteLine(text: "", time: 216, isMark: true)]

    /// A valid answer; `sections` and `filled` replace the defaults when given.
    func answer(sections: String? = nil, filled: String? = nil) -> String {
        let s = sections ?? #"""
            [{"title": "Decisions", "items": [{"text": "Use five seeds", "time": "02:39", "owner": null}]},
             {"title": "Action items", "items": [{"text": "Send method draft", "time": "03:47", "owner": "Me"}]}]
            """#
        let f = filled ?? #"[{"index": 0, "detail": "Only one seed so far; run five."}]"#
        return #"{"overview": "Planned reruns.", "sections": "# + s + #", "filled_notes": "# + f + "}"
    }

    func parse(_ raw: String, duration: Double = 300) throws -> Summary {
        try SummaryParser.parse(raw, template: template, notes: notes, duration: duration, model: "m1")
    }

    @Test("a valid answer becomes a Summary with times in seconds, owners and provenance")
    func valid() throws {
        let s = try parse(answer())
        #expect(s.templateID == "t")
        #expect(s.model == "m1")
        #expect(s.overview == "Planned reruns.")
        #expect(s.sections == [
            SummarySection(title: "Decisions", items: [SummaryItem(text: "Use five seeds", time: 159)]),
            SummarySection(title: "Action items", items: [SummaryItem(text: "Send method draft", time: 227, owner: "Me")]),
        ])
    }

    @Test("every note gets a filled entry, in note order; notes the model skipped have an empty detail")
    func filledNotes() throws {
        let s = try parse(answer())
        #expect(s.filledNotes == [FilledNote(note: notes[0], detail: "Only one seed so far; run five."),
                                  FilledNote(note: notes[1], detail: "")])
    }

    @Test("a missing filled_notes key means no note was filled")
    func filledNotesAbsent() throws {
        let raw = #"{"overview": "x", "sections": [{"title": "Decisions", "items": []}, {"title": "Action items", "items": []}]}"#
        #expect(try parse(raw).filledNotes.map(\.detail) == ["", ""])
    }

    @Test("```json fences and surrounding prose are tolerated")
    func fencesAndProse() throws {
        let expected = try parse(answer())
        #expect(try parse("```json\n\(answer())\n```") == expected)
        #expect(try parse("Here is the summary:\n```\n\(answer())\n```\nLet me know!") == expected)
        #expect(try parse("Sure! \(answer()) Hope that helps.") == expected)
    }

    @Test("leftover <think> blocks are stripped, even if they contain braces")
    func thinkStripped() throws {
        let raw = "<think>The user wants {json}. Let me plan.</think>\n\(answer())"
        #expect(try parse(raw) == parse(answer()))
    }

    @Test("sections come back in template order, matched ignoring case and surrounding spaces")
    func reorderedAndNormalised() throws {
        let raw = answer(sections: #"""
            [{"title": " action ITEMS ", "items": []}, {"title": "decisions", "items": []}]
            """#)
        #expect(try parse(raw).sections.map(\.title) == ["Decisions", "Action items"])
    }

    @Test("an empty section is accepted")
    func emptySectionOK() throws {
        let raw = answer(sections: #"[{"title": "Decisions", "items": []}, {"title": "Action items", "items": []}]"#)
        #expect(try parse(raw).sections.allSatisfy { $0.items.isEmpty })
    }

    @Test("blank owners become nil; item text and owners are trimmed")
    func ownersNormalised() throws {
        let raw = answer(sections: #"""
            [{"title": "Decisions", "items": []},
             {"title": "Action items", "items": [{"text": "  Rerun  ", "time": null, "owner": "  "},
                                                 {"text": "Ask Priya", "owner": " Advisor "}]}]
            """#)
        #expect(try parse(raw).sections[1].items == [SummaryItem(text: "Rerun"), SummaryItem(text: "Ask Priya", owner: "Advisor")])
    }

    @Test("same input parses to identical summaries")
    func deterministic() throws {
        // Key order from JSONEncoder is only stable with .sortedKeys.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try parse(answer()) == parse(answer()))
        #expect(try encoder.encode(parse(answer())) == encoder.encode(parse(answer())))
    }

    // MARK: Guards

    @Test("guard: text that is not JSON throws invalidJSON")
    func notJSON() {
        #expect(throws: SummaryError.self) { try parse("I could not summarise this meeting.") }
        do { _ = try parse("no braces here"); Issue.record("did not throw") } catch {
            guard case SummaryError.invalidJSON = error else { Issue.record("wrong error \(error)"); return }
        }
    }

    @Test("guard: JSON of the wrong shape throws invalidJSON",
          arguments: [#"{"overview": "x"}"#, #"{"overview": 3, "sections": []}"#, #"{"overview": "x", "sections": "none"}"#, "{ broken"])
    func wrongShape(raw: String) {
        do { _ = try parse(raw); Issue.record("did not throw") } catch {
            guard case SummaryError.invalidJSON = error else { Issue.record("wrong error \(error)"); return }
        }
    }

    @Test("guard: a missing required section throws missingSection")
    func missingSection() {
        let raw = answer(sections: #"[{"title": "Decisions", "items": []}]"#)
        #expect(throws: SummaryError.missingSection("Action items")) { try parse(raw) }
    }

    @Test("guard: a section not in the template throws unexpectedSection")
    func unexpectedSection() {
        let raw = answer(sections: #"""
            [{"title": "Decisions", "items": []}, {"title": "Action items", "items": []}, {"title": "Gossip", "items": []}]
            """#)
        #expect(throws: SummaryError.unexpectedSection("Gossip")) { try parse(raw) }
    }

    @Test("guard: a repeated section throws duplicateSection")
    func duplicateSection() {
        let raw = answer(sections: #"""
            [{"title": "Decisions", "items": []}, {"title": "Action items", "items": []}, {"title": "decisions", "items": []}]
            """#)
        #expect(throws: SummaryError.duplicateSection("Decisions")) { try parse(raw) }
    }

    @Test("guard: a time that is not mm:ss throws invalidTime")
    func badTime() {
        let raw = answer(sections: #"""
            [{"title": "Decisions", "items": [{"text": "x", "time": "about 2 minutes in"}]}, {"title": "Action items", "items": []}]
            """#)
        #expect(throws: SummaryError.invalidTime("about 2 minutes in")) { try parse(raw) }
    }

    @Test("guard: a time past the end of the meeting is rejected, not dropped")
    func timeOutOfRange() {
        // 03:47 is 227 s; the meeting is 200 s long.
        #expect(throws: SummaryError.timeOutOfRange("03:47", duration: 200)) { try parse(answer(), duration: 200) }
    }

    @Test("a time exactly at the end of the meeting is accepted")
    func timeAtEnd() throws {
        #expect(try parse(answer(), duration: 227).sections[1].items[0].time == 227)
    }

    @Test("guard: a filled_notes index outside the notes throws noteIndexOutOfRange", arguments: [-1, 2, 99])
    func noteIndexOutOfRange(index: Int) {
        let raw = answer(filled: #"[{"index": "# + String(index) + #", "detail": "x"}]"#)
        #expect(throws: SummaryError.noteIndexOutOfRange(index, noteCount: 2)) { try parse(raw) }
    }

    @Test("guard: the same filled_notes index twice throws duplicateNoteIndex")
    func duplicateNoteIndex() {
        let raw = answer(filled: #"[{"index": 1, "detail": "a"}, {"index": 1, "detail": "b"}]"#)
        #expect(throws: SummaryError.duplicateNoteIndex(1)) { try parse(raw) }
    }
}
