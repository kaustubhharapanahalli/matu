import Foundation
import Testing
@testable import MatuCore

/// Tests for the prompt builder.
@Suite("PromptBuilder")
struct PromptBuilderTests {
    let template = BuiltInTemplates.oneToOne

    @Test("transcript lines are [mm:ss] Speaker: text, h:mm:ss past an hour")
    func lines() {
        #expect(PromptBuilder.transcriptLine(.init(start: 65.7, end: 70, speaker: .me, text: "Hello")) == "[01:05] Me: Hello")
        #expect(PromptBuilder.transcriptLine(.init(start: 3725, end: 3730, speaker: .others, text: "Hi")) == "[1:02:05] Others: Hi")
        #expect(PromptBuilder.transcriptLine(.init(start: 1, end: 2, speaker: .room, text: "Yes")) == "[00:01] Room: Yes")
    }

    @Test("notes are listed with their index and time; marks and pre-recording notes are labelled")
    func notesBlock() {
        let notes = [NoteLine(text: "check seeds", time: 126),
                     NoteLine(text: "", time: 216, isMark: true),
                     NoteLine(text: "agenda: deadline", time: nil)]
        #expect(PromptBuilder.notesBlock(notes) == """
            0. [02:06] check seeds
            1. [03:36] ◆ (marked moment, no text)
            2. [before recording] agenda: deadline
            """)
        #expect(PromptBuilder.notesBlock([]) == "(none)")
    }

    @Test("the single-call prompt names the JSON shape, every section title and the time rules")
    func singleCallContent() throws {
        let msgs = PromptBuilder.summaryMessages(template: template, notes: try SummaryFixtures.notes(),
                                                 segments: try SummaryFixtures.transcript(),
                                                 duration: SummaryFixtures.duration)
        #expect(msgs.map(\.role) == [.system, .user])
        let system = msgs[0].content
        #expect(system.contains("ONLY"))
        #expect(system.contains(#""filled_notes": [{"index": integer, "detail": string}]"#))
        for title in template.sections { #expect(system.contains("\"\(title)\"")) }
        #expect(system.contains("between 00:00 and 05:00"))
        #expect(system.contains(template.instructions))
        // A long example title gave 15-word titles on real meetings.
        #expect(system.contains("at most eight words"))
        let user = msgs[1].content
        #expect(user.contains("[00:08] Me: Sure. I finished the baseline runs"))
        #expect(user.contains("0. [02:06] how many seeds?"))
    }

    @Test("the single-call prompt matches its snapshot byte for byte")
    func singleCallSnapshot() throws {
        let msgs = PromptBuilder.summaryMessages(template: template, notes: try SummaryFixtures.notes(),
                                                 segments: try SummaryFixtures.transcript(),
                                                 duration: SummaryFixtures.duration)
        try SummaryFixtures.assertSnapshot(renderMessages(msgs), "prompt-single.txt")
    }

    @Test("map prompts ask for timed plain-text notes on one part, not JSON")
    func mapContent() throws {
        let segs = Array(try SummaryFixtures.transcript()[10..<15])
        let msgs = PromptBuilder.mapMessages(template: template, notes: try SummaryFixtures.notes(),
                                             chunk: segs, part: 2, of: 4)
        #expect(msgs.map(\.role) == [.system, .user])
        #expect(msgs[0].content.contains("part 2 of 4"))
        #expect(msgs[0].content.contains("Write plain text, no JSON."))
        #expect(msgs[1].content.contains("[01:41] Others: Does it beat the baseline"))
        #expect(msgs[1].content.contains("from [01:41] to [02:19]"))
    }

    @Test("the reduce prompt carries every partial in order and asks for the JSON")
    func reduceContent() throws {
        let msgs = PromptBuilder.reduceMessages(template: template, notes: try SummaryFixtures.notes(),
                                                partials: ["- [00:10] first", "- [02:00] second"],
                                                duration: SummaryFixtures.duration)
        let user = msgs[1].content
        let a = try #require(user.range(of: "- [00:10] first"))
        let b = try #require(user.range(of: "- [02:00] second"))
        #expect(a.lowerBound < b.lowerBound)
        #expect(user.contains("Notes on part 1 of 2"))
        #expect(msgs[0].content.contains(#""sections": [{"title": string"#))
        #expect(msgs[0].content.contains("ONLY"))
    }

    @Test("map and reduce prompts match their snapshot byte for byte")
    func mapReduceSnapshot() throws {
        let segs = try SummaryFixtures.transcript()
        let notes = try SummaryFixtures.notes()
        let map = PromptBuilder.mapMessages(template: template, notes: notes, chunk: Array(segs[0..<3]), part: 1, of: 2)
        let reduce = PromptBuilder.reduceMessages(template: template, notes: notes,
                                                  partials: ["- [00:08] baselines done", "- [03:47] method draft by Monday (Me)"],
                                                  duration: SummaryFixtures.duration)
        try SummaryFixtures.assertSnapshot(renderMessages(map) + "\n" + renderMessages(reduce), "prompt-map-reduce.txt")
    }

    @Test("the correction message names the problem and asks for JSON only")
    func correction() {
        let m = PromptBuilder.correctionMessage(for: .missingSection("Decisions"))
        #expect(m.role == .user)
        #expect(m.content.contains("Decisions"))
        #expect(m.content.contains("ONLY"))
    }

    @Test("building the same prompt twice gives identical messages")
    func deterministic() throws {
        let build = { PromptBuilder.summaryMessages(template: self.template, notes: try SummaryFixtures.notes(),
                                                    segments: try SummaryFixtures.transcript(), duration: 300) }
        #expect(try build() == build())
    }
}
