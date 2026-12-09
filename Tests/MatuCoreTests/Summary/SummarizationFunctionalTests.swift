import Foundation
import Testing
@testable import MatuCore

/// Functional tests: fixture transcript + notes → Summarizer (scripted model)
/// → SummaryRenderer → compared with the expected `summary.md`.
@Suite("SummarizationFunctional")
struct SummarizationFunctionalTests {
    let template = BuiltInTemplates.oneToOne
    let model = "fixture-model"

    func summarise(chat: ScriptedSummaryChat, contextTokens: Int = 8000) async throws -> String {
        let summary = try await Summarizer(chat: chat, model: model).summarize(
            segments: try SummaryFixtures.transcript(), notes: try SummaryFixtures.notes(),
            template: template, duration: SummaryFixtures.duration, contextTokens: contextTokens)
        return SummaryRenderer.markdown(summary, title: "Advisor sync")
    }

    @Test("the fixture meeting renders to the expected summary.md in one call")
    func singleCallEndToEnd() async throws {
        #expect(try SummaryFixtures.transcript().count == 30)
        let chat = ScriptedSummaryChat([.text(try SummaryFixtures.text("model-response.txt"))])
        let markdown = try await summarise(chat: chat)
        #expect(chat.requests.count == 1)
        #expect(markdown == (try SummaryFixtures.text("expected-summary.md")))
    }

    @Test("a small context forces N map calls and one reduce call, giving the same summary.md")
    func multiChunkEndToEnd() async throws {
        let segments = try SummaryFixtures.transcript()
        let notes = try SummaryFixtures.notes()
        let context = 2600
        let budget = Summarizer.transcriptBudget(contextTokens: context, template: template,
                                                 notes: notes, duration: SummaryFixtures.duration)
        let n = TranscriptChunker.chunks(segments, maxTokens: budget, overlapSegments: Summarizer.overlapSegments).count
        try #require(n >= 3, "fixture should split into several chunks at \(context) tokens, got \(n) (budget \(budget))")

        let partials = (1...n).map { "- [00:0\($0)] notes for part \($0)" }
        let chat = ScriptedSummaryChat(partials.map { .text($0) } + [.text(try SummaryFixtures.text("model-response.txt"))])
        let markdown = try await summarise(chat: chat, contextTokens: context)

        try #require(chat.requests.count == n + 1)
        for i in 0..<n {
            #expect(chat.requests[i].messages[0].content.contains("part \(i + 1) of \(n)"), "map call \(i + 1)")
        }
        let reduce = chat.requests[n].messages
        #expect(reduce == PromptBuilder.reduceMessages(template: template, notes: notes, partials: partials,
                                                       duration: SummaryFixtures.duration))
        #expect(markdown == (try SummaryFixtures.text("expected-summary.md")))
    }

    @Test("running the pipeline twice gives byte-identical summary.md and identical requests")
    func deterministic() async throws {
        let raw = try SummaryFixtures.text("model-response.txt")
        let a = ScriptedSummaryChat([.text(raw)]), b = ScriptedSummaryChat([.text(raw)])
        let first = try await summarise(chat: a)
        let second = try await summarise(chat: b)
        #expect(Data(first.utf8) == Data(second.utf8))
        #expect(a.requests == b.requests)
    }
}
