import Foundation
import Testing
@testable import MatuCore

/// Tests for the map-reduce summariser.
@Suite("Summarizer")
struct SummarizerTests {
    let template = SummaryTemplate(id: "t", name: "Test", sections: ["Decisions", "Action items"])
    let segments = [
        TranscriptSegment(start: 0, end: 4, speaker: .others, text: "Let's use five seeds."),
        TranscriptSegment(start: 5, end: 9, speaker: .me, text: "I will send the draft."),
    ]
    let notes = [NoteLine(text: "seeds", time: 1)]
    static let valid = #"""
        {"overview": "Short.", "topics": [{"title": "Seeds", "time": "00:00", "summary": "Five seeds.", "points": []}],
         "sections": [{"title": "Decisions", "items": [{"text": "Five seeds", "time": "00:00", "owner": null}]},
         {"title": "Action items", "items": [{"text": "Send draft", "time": "00:05", "owner": "Me"}]}],
         "filled_notes": [{"index": 0, "detail": "Five seeds were agreed."}]}
        """#

    func run(_ chat: ScriptedSummaryChat, segments: [TranscriptSegment]? = nil,
             contextTokens: Int = 8000) async throws -> Summary {
        try await Summarizer(chat: chat, model: "m1").summarize(
            segments: segments ?? self.segments, notes: notes, template: template,
            duration: 10, contextTokens: contextTokens)
    }

    @Test("a transcript that fits is summarised in one call, at temperature 0 with a fixed seed")
    func singleCall() async throws {
        let chat = ScriptedSummaryChat([.text(Self.valid)])
        let s = try await run(chat)
        #expect(chat.requests.count == 1)
        let r = try #require(chat.requests.first)
        #expect(r.model == "m1")
        #expect(r.temperature == 0)
        #expect(r.seed == Summarizer.seed)
        #expect(r.messages == PromptBuilder.summaryMessages(template: template, notes: notes, segments: segments, duration: 10))
        #expect(s.model == "m1")
        #expect(s.sections[1].items == [SummaryItem(text: "Send draft", time: 5, owner: "Me")])
    }

    @Test("whitespace-only segments are left out of the prompt")
    func blankSegmentsOmitted() async throws {
        let chat = ScriptedSummaryChat([.text(Self.valid)])
        let withBlank = [segments[0], TranscriptSegment(start: 4, end: 5, speaker: .me, text: "  \n"), segments[1]]
        _ = try await run(chat, segments: withBlank)
        #expect(chat.requests.first?.messages == PromptBuilder.summaryMessages(
            template: template, notes: notes, segments: segments, duration: 10))
    }

    @Test("guard: no segments throws noSpeech without calling the model")
    func noSegments() async {
        let chat = ScriptedSummaryChat([])
        await #expect(throws: SummaryError.noSpeech) { try await run(chat, segments: []) }
        #expect(chat.requests.isEmpty)
    }

    @Test("guard: only whitespace throws noSpeech without calling the model")
    func onlyWhitespace() async {
        let chat = ScriptedSummaryChat([])
        let blank = [TranscriptSegment(start: 0, end: 1, speaker: .me, text: " "),
                     TranscriptSegment(start: 1, end: 2, speaker: .others, text: "\n\t")]
        await #expect(throws: SummaryError.noSpeech) { try await run(chat, segments: blank) }
        #expect(chat.requests.isEmpty)
    }

    @Test("an invalid first answer is retried once, with the answer and a correction appended")
    func retryOnce() async throws {
        let chat = ScriptedSummaryChat([.text("Sorry, here are some thoughts."), .text(Self.valid)])
        let s = try await run(chat)
        #expect(s.overview == "Short.")
        try #require(chat.requests.count == 2)
        let first = chat.requests[0].messages
        let expectedRetry = first + [
            ChatMessage(role: .assistant, content: "Sorry, here are some thoughts."),
            PromptBuilder.correctionMessage(for: .invalidJSON("no JSON object found")),
        ]
        #expect(chat.requests[1].messages == expectedRetry)
        #expect(chat.requests[1].temperature == 0 && chat.requests[1].seed == Summarizer.seed)
    }

    @Test("guard: a missing section triggers the retry; a second failure throws invalidOutput keeping the raw text")
    func twoFailures() async throws {
        let missing = #"{"overview": "x", "topics": [], "sections": [{"title": "Decisions", "items": []}]}"#
        let chat = ScriptedSummaryChat([.text(missing), .text("still not JSON")])
        await #expect(throws: SummaryError.invalidOutput(raw: "still not JSON")) { try await run(chat) }
        try #require(chat.requests.count == 2)
        #expect(chat.requests[1].messages.last == PromptBuilder.correctionMessage(for: .missingSection("Action items")))
    }

    @Test("guard: a chat error propagates unchanged on the first call")
    func chatErrorFirstCall() async {
        let err = ChatModelError.serverUnreachable(URL(string: "http://localhost:1234/v1")!)
        let chat = ScriptedSummaryChat([.error(err)])
        await #expect(throws: err) { try await run(chat) }
        #expect(chat.requests.count == 1)
    }

    @Test("guard: a chat error during the retry propagates unchanged")
    func chatErrorOnRetry() async {
        let err = ChatModelError.modelNotFound(requested: "m1", available: ["other"])
        let chat = ScriptedSummaryChat([.text("nope"), .error(err)])
        await #expect(throws: err) { try await run(chat) }
    }

    @Test("guard: a chat error during a map call propagates unchanged and stops the run")
    func chatErrorInMap() async throws {
        let long = try SummaryFixtures.transcript()
        let err = ChatModelError.http(status: 500, body: "boom")
        let chat = ScriptedSummaryChat([.text("- [00:08] part one"), .error(err)])
        await #expect(throws: err) { try await run(chat, segments: long, contextTokens: 2600) }
        #expect(chat.requests.count == 2)
    }

    @Test("guard: a context too small for the prompt itself throws contextTooSmall without calling the model")
    func contextTooSmall() async {
        let chat = ScriptedSummaryChat([])
        do {
            _ = try await run(chat, contextTokens: 300)
            Issue.record("did not throw")
        } catch SummaryError.contextTooSmall(let tokens, _) {
            #expect(tokens == 300)
        } catch {
            Issue.record("wrong error \(error)")
        }
        #expect(chat.requests.isEmpty)
    }

    @Test("guard: map notes too long to reduce in one call throw contextTooSmall instead of overflowing")
    func reduceOverflow() async throws {
        let long = try SummaryFixtures.transcript()
        let huge = "- [00:08] " + String(repeating: "very long notes ", count: 400)
        let chat = ScriptedSummaryChat(Array(repeating: .text(huge), count: 30))
        do {
            _ = try await run(chat, segments: long, contextTokens: 2600)
            Issue.record("did not throw")
        } catch SummaryError.contextTooSmall(let tokens, _) {
            #expect(tokens == 2600)
        } catch {
            Issue.record("wrong error \(error)")
        }
        // Every map call ran; no reduce call was sent.
        #expect(chat.requests.allSatisfy { $0.messages[0].content.contains("You are taking notes on part") })
    }

    // MARK: fitting the real context

    @Test("every request, map parts included, fits the usable context with the answer reserve",
          arguments: [2400, 2600, 3000, 8000])
    func everyRequestFits(context: Int) async throws {
        let long = try SummaryFixtures.transcript()
        let chat = ScriptedSummaryChat(Array(repeating: .text("- [00:01] n"), count: 60) + [.text(Self.valid)])
        _ = try? await run(chat, segments: long, contextTokens: context)
        let usable = Summarizer.usableContext(context)
        #expect(!chat.requests.isEmpty)
        for r in chat.requests {
            #expect(Summarizer.promptTokens(r.messages) + Summarizer.responseReserve(usable) <= usable)
        }
    }

    @Test("every request, map parts and the retry included, caps the answer at the reserve",
          arguments: [2600, 8000, 32000])
    func everyRequestCapsTheAnswer(context: Int) async throws {
        // Without a cap, a model stuck repeating itself at temperature 0
        // generates until the context is full (24 000 tokens, 10 minutes,
        // seen with Ollama on 2026-12-03).
        let long = try SummaryFixtures.transcript()
        let chat = ScriptedSummaryChat(Array(repeating: .text("- [00:01] n"), count: 60)
                                       + [.text("not json"), .text(Self.valid)])
        _ = try? await run(chat, segments: long, contextTokens: context)
        let reserve = Summarizer.responseReserve(Summarizer.usableContext(context))
        #expect(chat.requests.count >= 2)
        for r in chat.requests {
            #expect(r.maxTokens == reserve)
        }
    }

    @Test("guard: an answer cut off at the token limit propagates without a retry")
    func cutOffIsNotRetried() async throws {
        let chat = ScriptedSummaryChat([.error(ChatModelError.answerCutOff(maxTokens: 1666)), .text(Self.valid)])
        await #expect(throws: ChatModelError.answerCutOff(maxTokens: 1666)) { try await run(chat) }
        #expect(chat.requests.count == 1)
    }

    @Test("the usable context leaves a sixth for the estimate running short of the real count")
    func usableContextMargin() {
        // Measured 2026-12-01 on Gemma 4: 5,825 estimated tokens were 6,314 real (+8.4%).
        #expect(Summarizer.usableContext(6000) == 5000)
        #expect(Summarizer.usableContext(8000) == 6666)
        #expect(Double(Summarizer.usableContext(8000)) * 6314 / 5825 <= 8000)
    }

    static func overflow(_ size: Int?) -> ScriptedSummaryChat.Reply {
        .error(ChatModelError.contextExceeded(serverContext: size))
    }

    @Test("a context overflow re-plans once at the context the server names, splitting the meeting")
    func replanAtServerContext() async throws {
        let long = try SummaryFixtures.transcript()
        let n = TranscriptChunker.chunks(long, maxTokens: Summarizer.transcriptBudget(
            contextTokens: 2600, template: template, notes: notes, duration: 10),
            overlapSegments: Summarizer.overlapSegments).count
        try #require(n >= 2)
        let chat = ScriptedSummaryChat([Self.overflow(2600)]
            + Array(repeating: .text("- [00:01] n"), count: n) + [.text(Self.valid)])
        _ = try await run(chat, segments: long, contextTokens: 8000)
        #expect(chat.requests.count == 1 + n + 1)
        #expect(!chat.requests[0].messages[0].content.contains("You are taking notes on part"))
        #expect(chat.requests[1].messages[0].content.contains("part 1 of \(n)"))
    }

    @Test("a context overflow that names no smaller size re-plans at half the context",
          arguments: [nil, 8000, 9000] as [Int?])
    func replanAtHalf(named: Int?) async throws {
        let long = try SummaryFixtures.transcript()
        let n = TranscriptChunker.chunks(long, maxTokens: Summarizer.transcriptBudget(
            contextTokens: 4000, template: template, notes: notes, duration: 10),
            overlapSegments: Summarizer.overlapSegments).count
        let maps: [ScriptedSummaryChat.Reply] = n == 1 ? [] : Array(repeating: .text("- [00:01] n"), count: n)
        let chat = ScriptedSummaryChat([Self.overflow(named)] + maps + [.text(Self.valid)])
        _ = try await run(chat, segments: long, contextTokens: 8000)
        let usable = Summarizer.usableContext(4000)
        for r in chat.requests.dropFirst() {
            #expect(Summarizer.promptTokens(r.messages) + Summarizer.responseReserve(usable) <= usable)
        }
        #expect(chat.requests.count == 1 + (n == 1 ? 1 : n + 1))
    }

    @Test("guard: a second context overflow propagates unchanged; the meeting is re-planned only once")
    func replanOnlyOnce() async throws {
        let chat = ScriptedSummaryChat([Self.overflow(4096), Self.overflow(4096)])
        await #expect(throws: ChatModelError.contextExceeded(serverContext: 4096)) { try await run(chat) }
        #expect(chat.requests.count == 2)
    }
}
