import Foundation
import Testing
@testable import MatuCore

/// Tests for parsing and validating model output.
@Suite("SummaryParser")
struct SummaryParserTests {
    let template = SummaryTemplate(id: "t", name: "Test", sections: ["Decisions", "Action items"])
    let notes = [NoteLine(text: "seeds?", time: 126), NoteLine(text: "", time: 216, isMark: true)]

    /// The default topics: one with a labelled, timed point.
    static let defaultTopics = #"""
        [{"title": "Seed count for the paper", "time": "02:04", "summary": "One seed is not enough; run five.",
          "points": [{"label": "Decision", "text": "Every table uses five seeds.", "time": "02:39"}]}]
        """#

    /// A valid answer; `sections`, `filled` and `topics` replace the defaults when given.
    func answer(sections: String? = nil, filled: String? = nil, topics: String? = nil,
                extra: String = "") -> String {
        let s = sections ?? #"""
            [{"title": "Decisions", "items": [{"text": "Use five seeds", "time": "02:39", "owner": null}]},
             {"title": "Action items", "items": [{"text": "Send method draft", "time": "03:47", "owner": "Me"}]}]
            """#
        let f = filled ?? #"[{"index": 0, "detail": "Only one seed so far; run five."}]"#
        let t = topics ?? Self.defaultTopics
        return #"{"# + extra + #""overview": "Planned reruns.", "topics": "# + t + #", "sections": "# + s
            + #", "filled_notes": "# + f + "}"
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
        let raw = #"{"overview": "x", "topics": [], "sections": [{"title": "Decisions", "items": []}, {"title": "Action items", "items": []}]}"#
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

    // MARK: Topics, people and title

    @Test("topics come back in order with times in seconds and labelled points")
    func topics() throws {
        #expect(try parse(answer()).topics == [
            SummaryTopic(title: "Seed count for the paper", time: 124, summary: "One seed is not enough; run five.",
                         points: [SummaryPoint(label: "Decision", text: "Every table uses five seeds.", time: 159)]),
        ])
    }

    @Test("topics are put in time order; an untimed topic stays after the topic it followed")
    func topicsSortedByTime() throws {
        let raw = answer(topics: #"""
            [{"title": "C", "time": "04:00"}, {"title": "C2"}, {"title": "A", "time": "01:00"},
             {"title": "B", "time": "02:30"}, {"title": "A2", "time": "01:00"}]
            """#)
        #expect(try parse(raw).topics.map(\.title) == ["A", "A2", "B", "C", "C2"])
    }

    @Test("untimed topics before any timed one stay first, in their order")
    func untimedTopicsFirst() throws {
        let raw = answer(topics: #"[{"title": "X"}, {"title": "Y"}, {"title": "B", "time": "02:00"}, {"title": "A", "time": "01:00"}]"#)
        #expect(try parse(raw).topics.map(\.title) == ["X", "Y", "A", "B"])
    }

    @Test("title and people are read and trimmed; people without a name are dropped")
    func titleAndPeople() throws {
        let raw = answer(extra: #""title": "  Seeds and the workshop deadline ", "people": [{"name": " Priya ", "role": " Advisor "}, {"name": "Me", "role": ""}, {"name": "  ", "role": "x"}], "#)
        let s = try parse(raw)
        #expect(s.title == "Seeds and the workshop deadline")
        #expect(s.people == [SummaryPerson(name: "Priya", role: "Advisor"), SummaryPerson(name: "Me", role: "")])
    }

    @Test("a missing title or people list means none; a missing role is empty")
    func titleAndPeopleAbsent() throws {
        #expect(try parse(answer()).title == "")
        #expect(try parse(answer()).people == [])
        #expect(try parse(answer(extra: #""people": [{"name": "Priya"}], "#)).people == [SummaryPerson(name: "Priya")])
    }

    @Test("a blank or missing label becomes nil; a topic without summary or points is kept empty")
    func labelsNormalised() throws {
        let raw = answer(topics: #"""
            [{"title": "A", "time": null, "summary": "s", "points": [{"label": "  ", "text": " one "}, {"text": "two", "time": null}]},
             {"title": "B"}]
            """#)
        #expect(try parse(raw).topics == [
            SummaryTopic(title: "A", summary: "s", points: [SummaryPoint(text: "one"), SummaryPoint(text: "two")]),
            SummaryTopic(title: "B", summary: ""),
        ])
    }

    @Test("repair: points written as plain strings become unlabelled points")
    func pointsAsStrings() throws {
        let raw = answer(topics: #"[{"title": "A", "time": "00:10", "summary": "s", "points": ["First.", "Second."]}]"#)
        #expect(try parse(raw).topics[0].points == [SummaryPoint(text: "First."), SummaryPoint(text: "Second.")])
    }

    @Test("repair: a time missing its closing quote is mended, before , } or ]")
    func missingTimeQuote() throws {
        let raw = answer(sections: #"""
            [{"title": "Decisions", "items": [{"text": "Use five seeds", "time": "02:39, "owner": null}]},
             {"title": "Action items", "items": [{"text": "Send method draft", "owner": "Me", "time": "03:47}]}]
            """#)
        #expect(try parse(raw).sections == parse(answer()).sections)
    }

    @Test("repair: text that only looks like a broken time is left alone")
    func timeRepairIsNarrow() {
        #expect(SummaryParser.repairTimeQuotes(#"{"time": "02:39"}"#) == #"{"time": "02:39"}"#)
        #expect(SummaryParser.repairTimeQuotes(#"{"text": "at 02:39, then"}"#) == #"{"text": "at 02:39, then"}"#)
        #expect(SummaryParser.repairTimeQuotes(#"{"time": "1:02:39]"#) == #"{"time": "1:02:39"]"#)
    }

    @Test("repair: stray closing braces or text with braces after the object are ignored")
    func strayAfterObject() throws {
        let expected = try parse(answer())
        #expect(try parse(answer() + "}") == expected)
        #expect(try parse(answer() + "]}\n") == expected)
        #expect(try parse(answer() + "\nNote: {not json}") == expected)
    }

    @Test("braces inside strings do not end the object early")
    func bracesInStrings() throws {
        let raw = answer(topics: #"[{"title": "Set {A} and \"quotes\" }", "time": null, "summary": "}", "points": []}]"#)
        #expect(try parse(raw).topics[0].title == #"Set {A} and "quotes" }"#)
    }

    @Test("guard: an answer without topics throws invalidJSON")
    func topicsRequired() {
        let raw = #"{"overview": "x", "sections": [{"title": "Decisions", "items": []}, {"title": "Action items", "items": []}]}"#
        do { _ = try parse(raw); Issue.record("did not throw") } catch {
            guard case SummaryError.invalidJSON(let why) = error else { Issue.record("wrong error \(error)"); return }
            #expect(why.contains("topics"))
        }
    }

    @Test("guard: a topic or point time outside the meeting is rejected")
    func topicTimesValidated() {
        let late = answer(topics: #"[{"title": "A", "time": "09:00", "summary": "s", "points": []}]"#)
        #expect(throws: SummaryError.timeOutOfRange("09:00", duration: 300)) { try parse(late) }
        let bad = answer(topics: #"[{"title": "A", "time": "00:10", "summary": "s", "points": [{"text": "p", "time": "soon"}]}]"#)
        #expect(throws: SummaryError.invalidTime("soon")) { try parse(bad) }
    }

    @Test("a cut-off answer is still refused, not half-read")
    func truncatedRefused() {
        let raw = String(answer().dropLast(40))
        #expect(throws: SummaryError.self) { try parse(raw) }
    }
}
