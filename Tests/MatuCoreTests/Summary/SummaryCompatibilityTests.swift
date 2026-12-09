import Foundation
import Testing
@testable import MatuCore

/// Files written by Matu 0.1.x must still open after the 0.2 contract change
/// (title, people and topics on `Summary`; about, topic guidance and section
/// rules on `SummaryTemplate`).
@Suite("Summary and template compatibility with 0.1")
struct SummaryCompatibilityTests {
    @Test("A 0.1 summary.json (no title, people or topics) decodes with them empty")
    func oldSummary() throws {
        let json = #"""
            {"filledNotes": [], "model": "m", "overview": "Ablations reviewed.",
             "sections": [{"items": [{"owner": "Priya", "text": "Ask for GPU budget", "time": 83}],
                           "title": "Action items"}],
             "templateID": "general"}
            """#
        let s = try JSONDecoder().decode(Summary.self, from: Data(json.utf8))
        #expect(s.title == "" && s.people.isEmpty && s.topics.isEmpty)
        #expect(s.overview == "Ablations reviewed.")
        #expect(s.sections[0].items[0].time == 83)
    }

    @Test("The MCP fixture's saved 0.1 summary still decodes")
    func mcpFixture() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/mcp/meetings/2026-11-30_140000_abcd/summary.json")
        let s = try JSONDecoder().decode(Summary.self, from: Data(contentsOf: url))
        #expect(s.topics.isEmpty && s.templateID == "general")
    }

    @Test("A 0.1 custom template (no about, topic guidance or rules) decodes with them empty")
    func oldTemplate() throws {
        let json = #"{"id": "mine", "name": "Mine", "sections": ["Risks", "Action items"], "instructions": "Be brief.", "titleKeywords": ["sync"]}"#
        let t = try JSONDecoder().decode(SummaryTemplate.self, from: Data(json.utf8))
        #expect(t.about == "" && t.topicGuidance == "" && t.sectionRules.isEmpty)
        #expect(t.sections == ["Risks", "Action items"] && t.instructions == "Be brief.")
    }

    @Test("Guard: a template with no topic guidance still gets the General wording in its prompt")
    func oldTemplatePrompt() {
        let t = SummaryTemplate(id: "mine", name: "Mine", sections: ["Risks"])
        let system = PromptBuilder.summaryMessages(template: t, notes: [], segments: [], duration: 60)[0].content
        #expect(system.contains("Each subject discussed is one topic."))
        #expect(!system.contains("Meeting type: Mine.  "))
    }

    @Test("A summary round-trips through JSON with its new fields")
    func roundTrip() throws {
        let s = Summary(templateID: "g", title: "T", overview: "o", people: [SummaryPerson(name: "A", role: "r")],
                        topics: [SummaryTopic(title: "x", time: 3, summary: "s",
                                              points: [SummaryPoint(label: "L", text: "p", time: nil)])],
                        sections: [], filledNotes: [], model: "m")
        #expect(try JSONDecoder().decode(Summary.self, from: JSONEncoder().encode(s)) == s)
    }
}
