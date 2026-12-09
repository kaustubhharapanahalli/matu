import Foundation
import Testing
@testable import MatuCore

private enum AskFixtures {
    static let transcript: [TranscriptSegment] = [
        TranscriptSegment(start: 0, end: 4, speaker: .others, text: "Shall we start with PEMS-BAY?"),
        TranscriptSegment(start: 12.4, end: 18, speaker: .me, text: "I'll rerun the baseline with their normalisation."),
        TranscriptSegment(start: 19, end: 25, speaker: .others, text: "Good. Then the main table only needs METR-LA."),
    ]
    static let notes = [NoteLine(text: "PEMS-BAY normalisation?", time: 11), NoteLine(text: "", time: 20, isMark: true)]
    static let summary = Summary(
        templateID: "general", overview: "Agreed to hold back PEMS-BAY results.",
        topics: [SummaryTopic(title: "PEMS-BAY normalisation", time: 12, summary: "The baseline used a different scaler.",
                              points: [SummaryPoint(label: "Plan", text: "Rerun with their normalisation.", time: 12)])],
        sections: [SummarySection(title: "Decisions", items: [SummaryItem(text: "Main table uses METR-LA only.", time: 19)])],
        filledNotes: [], model: "m")
    static let duration: Double = 30

    static func answer(_ text: String, _ times: [String]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["answer": text, "times": times], options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

private func ask(_ chat: PipelineFakeChat, _ question: String = "What did we decide about PEMS-BAY?",
                 transcript: [TranscriptSegment] = AskFixtures.transcript, contextTokens: Int = 8000,
                 history: [ChatMessage] = []) async throws -> AskAnswer {
    try await MeetingAsker(chat: chat, model: "fixture-model", contextTokens: contextTokens)
        .ask(question, transcript: transcript, notes: AskFixtures.notes, summary: AskFixtures.summary,
             duration: AskFixtures.duration, history: history)
}

@Suite("Ask this meeting")
struct MeetingAskerTests {
    @Test("Parses the answer and keeps cited times inside the meeting; out-of-range and malformed times are dropped")
    func parsesAnswerAndTimes() async throws {
        let chat = PipelineFakeChat([.text(AskFixtures.answer("Rerun the baseline first.", ["00:12", "00:19", "00:12", "45:00", "soon"]))])
        let answer = try await ask(chat)
        #expect(answer == AskAnswer(text: "Rerun the baseline first.", citedTimes: [12, 19]))
        #expect(chat.requests.count == 1)
    }

    @Test("Each request uses the chosen model, temperature 0 and seed 42")
    func requestSettings() async throws {
        let chat = PipelineFakeChat([.text(AskFixtures.answer("a", []))])
        _ = try await ask(chat)
        let request = try #require(chat.requests.first)
        #expect(request.model == "fixture-model")
        #expect(request.temperature == 0)
        #expect(request.seed == 42)
    }

    @Test("The prompt holds the whole transcript, the notes and the summary, says to answer only from them, and asks for JSON")
    func promptContents() async throws {
        let chat = PipelineFakeChat([.text(AskFixtures.answer("a", []))])
        _ = try await ask(chat)
        let messages = try #require(chat.requests.first?.messages)
        #expect(messages.map(\.role) == [.system, .user])
        let system = messages[0].content
        #expect(system.contains("[00:12] Me: I'll rerun the baseline with their normalisation."))
        #expect(system.contains("[00:00] Others: Shall we start with PEMS-BAY?"))
        #expect(system.contains("PEMS-BAY normalisation?"))
        #expect(system.contains("Main table uses METR-LA only."))
        #expect(system.contains("Agreed to hold back PEMS-BAY results."))
        #expect(system.contains("Topic [00:12] PEMS-BAY normalisation: The baseline used a different scaler."))
        #expect(system.contains("- [00:12] Plan: Rerun with their normalisation."))
        #expect(system.contains("only"))
        #expect(system.contains(#""answer""#) && system.contains(#""times""#))
        #expect(system.contains("complete transcript"))
        #expect(messages[1].content == "What did we decide about PEMS-BAY?")
    }

    @Test("Earlier turns are sent between the meeting context and the new question, oldest first")
    func history() async throws {
        let chat = PipelineFakeChat([.text(AskFixtures.answer("a", []))])
        let history = [ChatMessage(role: .user, content: "First?"), ChatMessage(role: .assistant, content: "First answer.")]
        _ = try await ask(chat, "Second?", history: history)
        let messages = try #require(chat.requests.first?.messages)
        #expect(Array(messages.dropFirst()) == history + [ChatMessage(role: .user, content: "Second?")])
    }

    @Test("Reasoning and code fences around the JSON are stripped")
    func reasoningAndFences() async throws {
        let raw = "<think>Look at 00:12.</think>\nHere you go:\n```json\n" + AskFixtures.answer("Rerun first.", ["00:12"]) + "\n```"
        let chat = PipelineFakeChat([.text(raw)])
        #expect(try await ask(chat) == AskAnswer(text: "Rerun first.", citedTimes: [12]))
    }

    /// google/gemma-4-e4b in LM Studio copied the transcript's `[02:19]` form
    /// into "times" without quotes, twice, so a correct answer was thrown
    /// away as invalid JSON (live test, 2026-12-07). This is its reply's shape.
    @Test("Times written unquoted, as [mm:ss] or mm:ss, are read as times")
    func unquotedTimes() async throws {
        let raw = "```json\n{\n  \"answer\": \"Rerun first.\",\n  \"times\": [\n    [00:12],\n    00:19,\n    [0:00:25]\n  ]\n}\n```"
        let chat = PipelineFakeChat([.text(raw)])
        #expect(try await ask(chat) == AskAnswer(text: "Rerun first.", citedTimes: [12, 19, 25]))
        #expect(chat.requests.count == 1)
    }

    @Test("Guard: a time inside the answer's own text is left as written when the times need repair")
    func unquotedTimesKeepAnswerText() async throws {
        let raw = #"{"answer": "At [00:12] we agreed; see 00:19.", "times": [[00:12]]}"#
        let chat = PipelineFakeChat([.text(raw)])
        #expect(try await ask(chat) == AskAnswer(text: "At [00:12] we agreed; see 00:19.", citedTimes: [12]))
    }

    @Test("Guard: malformed output gets one retry with a correction, then succeeds")
    func retryOnce() async throws {
        let chat = PipelineFakeChat([.text("The baseline is rerun."), .text(AskFixtures.answer("Rerun.", ["00:19"]))])
        let answer = try await ask(chat)
        #expect(answer == AskAnswer(text: "Rerun.", citedTimes: [19]))
        let retry = try #require(chat.requests.last?.messages)
        #expect(chat.requests.count == 2)
        #expect(retry.count == 4)
        #expect(retry[2] == ChatMessage(role: .assistant, content: "The baseline is rerun."))
        #expect(retry[3].role == .user)
        #expect(retry[3].content.contains("JSON"))
    }

    @Test("Guard: malformed output twice throws invalidOutput keeping the raw text",
          arguments: ["no json here", #"{"answer": ""}"#, #"{"times": ["00:01"]}"#, #"{"answer": 3}"#])
    func malformedTwice(second: String) async throws {
        let chat = PipelineFakeChat([.text("nope"), .text(second)])
        await #expect(throws: AskError.invalidOutput(raw: second)) { try await ask(chat) }
        #expect(chat.requests.count == 2)
    }

    @Test("A missing times list is an answer with no citations")
    func missingTimes() async throws {
        let chat = PipelineFakeChat([.text(#"{"answer": "Not discussed in this meeting."}"#)])
        #expect(try await ask(chat) == AskAnswer(text: "Not discussed in this meeting.", citedTimes: []))
    }

    @Test("Guard: an empty or blank question throws emptyQuestion and calls no model", arguments: ["", "  \n "])
    func emptyQuestion(question: String) async throws {
        let chat = PipelineFakeChat([])
        await #expect(throws: AskError.emptyQuestion) { try await ask(chat, question) }
        #expect(chat.requests.isEmpty)
    }

    @Test("Guard: a non-finite or negative duration throws and calls no model", arguments: [-1.0, .nan, .infinity])
    func badDuration(duration: Double) async throws {
        let chat = PipelineFakeChat([])
        await #expect {
            try await MeetingAsker(chat: chat, model: "m").ask("Q?", transcript: AskFixtures.transcript, notes: [],
                                                             summary: nil, duration: duration)
        } throws: { error in
            if case AskError.invalidDuration = error { return true }
            return false
        }
        #expect(chat.requests.isEmpty)
    }

    @Test("ChatModelError from the server propagates unchanged")
    func chatErrorPropagates() async throws {
        let error = ChatModelError.serverUnreachable(URL(string: "http://localhost:1234/v1")!)
        let chat = PipelineFakeChat([.error(error)])
        await #expect(throws: error) { try await ask(chat) }
    }

    @Test("Guard: a transcript too big for the context sends keyword-matched segments and says it is an excerpt")
    func keywordSelection() async throws {
        var long: [TranscriptSegment] = (0..<400).map {
            TranscriptSegment(start: Double($0 * 5), end: Double($0 * 5 + 4), speaker: .others,
                              text: "Segment \($0): the weather was mild and lunch was late again.")
        }
        long[250] = TranscriptSegment(start: 1250, end: 1254, speaker: .me,
                                      text: "For PEMS-BAY we keep their normalisation.")
        let chat = PipelineFakeChat([.text(AskFixtures.answer("Keep their normalisation.", ["20:50"]))])
        let answer = try await MeetingAsker(chat: chat, model: "m", contextTokens: 2048)
            .ask("What did we decide about PEMS-BAY normalisation?", transcript: long, notes: [],
                 summary: AskFixtures.summary, duration: 2000)
        #expect(answer.citedTimes == [1250])
        let system = try #require(chat.requests.first?.messages.first?.content)
        #expect(system.contains("[20:50] Me: For PEMS-BAY we keep their normalisation."))
        #expect(!system.contains("Segment 3: the weather"))
        #expect(system.contains("1 of 400"))
        #expect(system.contains("not the complete transcript"))
        #expect(system.contains("Agreed to hold back PEMS-BAY results."))
        #expect(TranscriptChunker.estimatedTokens(text: system) <= 2048)
    }

    @Test("Guard: a context too small for even the prompt throws contextTooSmall and calls no model")
    func contextTooSmall() async throws {
        let chat = PipelineFakeChat([])
        await #expect {
            try await ask(chat, contextTokens: 100)
        } throws: { error in
            guard case AskError.contextTooSmall(let have, let needed) = error else { return false }
            return have == 100 && needed > 100
        }
        #expect(chat.requests.isEmpty)
    }

    private static func longMeeting() -> [TranscriptSegment] {
        var long: [TranscriptSegment] = (0..<400).map {
            TranscriptSegment(start: Double($0 * 5), end: Double($0 * 5 + 4), speaker: .others,
                              text: "Segment \($0): the weather was mild and lunch was late again.")
        }
        long[250] = TranscriptSegment(start: 1250, end: 1254, speaker: .me,
                                      text: "For PEMS-BAY we keep their normalisation.")
        return long
    }

    @Test("Every request and its answer allowance fit the usable context, not the whole of it",
          arguments: [1024, 2048, 8000])
    func requestFitsUsableContext(context: Int) async throws {
        let chat = PipelineFakeChat([.text(AskFixtures.answer("a", []))])
        _ = try await MeetingAsker(chat: chat, model: "m", contextTokens: context)
            .ask("PEMS-BAY normalisation?", transcript: Self.longMeeting(), notes: [],
                 summary: AskFixtures.summary, duration: 2000)
        let r = try #require(chat.requests.first)
        let prompt = r.messages.reduce(0) { $0 + TranscriptChunker.estimatedTokens(text: $1.content) + 4 }
        #expect(prompt + (r.maxTokens ?? 0) <= Summarizer.usableContext(context))
    }

    @Test("A context overflow is asked again once, cut to the context the server names")
    func overflowRetriesAtServerContext() async throws {
        let chat = PipelineFakeChat([.error(ChatModelError.contextExceeded(serverContext: 2048)),
                                     .text(AskFixtures.answer("Keep their normalisation.", ["20:50"]))])
        let answer = try await MeetingAsker(chat: chat, model: "m", contextTokens: 32_000)
            .ask("PEMS-BAY normalisation?", transcript: Self.longMeeting(), notes: [],
                 summary: AskFixtures.summary, duration: 2000)
        #expect(answer.citedTimes == [1250])
        try #require(chat.requests.count == 2)
        #expect(!chat.requests[0].messages[0].content.contains("not the complete transcript"))
        #expect(chat.requests[1].messages[0].content.contains("not the complete transcript"))
        #expect(chat.requests[1].maxTokens == max(MeetingAsker.minimumAnswerTokens, Summarizer.usableContext(2048) / 4))
    }

    @Test("Guard: a second context overflow propagates unchanged; the question is asked again only once")
    func overflowOnlyOnce() async throws {
        let error = ChatModelError.contextExceeded(serverContext: nil)
        let chat = PipelineFakeChat([.error(error), .error(error)])
        await #expect(throws: error) { try await ask(chat) }
        #expect(chat.requests.count == 2)
    }

    @Test("Determinism: the same inputs give identical requests")
    func determinism() async throws {
        let a = PipelineFakeChat([.text(AskFixtures.answer("a", ["00:12"]))])
        let b = PipelineFakeChat([.text(AskFixtures.answer("a", ["00:12"]))])
        let ra = try await ask(a)
        let rb = try await ask(b)
        #expect(ra == rb)
        #expect(a.requests == b.requests)
    }

    @Test("Functional: asks about a stored meeting, reading its transcript, notes and summary from disk")
    func functionalFromStore() async throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = Meeting(id: "2026-11-30_140000_ask1", title: "Sync", createdAt: PipelineFixtures.createdAt,
                        duration: AskFixtures.duration, mode: .call, status: .ready)
        try store.create(m)
        try store.saveTranscript(AskFixtures.transcript, id: m.id)
        try store.saveNotes(AskFixtures.notes, markdown: "n", id: m.id)
        try store.saveSummary(AskFixtures.summary, markdown: "s", id: m.id)

        let chat = PipelineFakeChat([.text(AskFixtures.answer("Rerun first.", ["00:12", "00:31"]))])
        let answer = try await MeetingAsker(chat: chat, model: "m").ask("What next?", meetingID: m.id, store: store)
        #expect(answer == AskAnswer(text: "Rerun first.", citedTimes: [12]))
        let system = try #require(chat.requests.first?.messages.first?.content)
        #expect(system.contains("Main table uses METR-LA only."))
        #expect(system.contains("PEMS-BAY normalisation?"))
    }

    @Test("Guard: asking about a stored meeting with no transcript throws noTranscript and calls no model")
    func functionalNoTranscript() async throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = Meeting(id: "2026-11-30_140000_ask2", title: "Sync", duration: 30, mode: .call, status: .failed)
        try store.create(m)
        let chat = PipelineFakeChat([])
        await #expect(throws: AskError.noTranscript(id: m.id)) {
            try await MeetingAsker(chat: chat, model: "m").ask("What next?", meetingID: m.id, store: store)
        }
        #expect(chat.requests.isEmpty)
    }

    // MARK: Live (MATU_LIVE=1)

    @Test("Live: google/gemma-4-e4b answers a question about the fixture meeting; structure only",
          .enabled(if: ProcessInfo.processInfo.environment["MATU_LIVE"] == "1",
                   "needs LM Studio at localhost:1234 with google/gemma-4-e4b; set MATU_LIVE=1"),
          .timeLimit(.minutes(5)))
    func live() async throws {
        let client = OpenAICompatibleClient(baseURL: URL(string: "http://localhost:1234/v1")!)
        let answer = try await MeetingAsker(chat: client, model: "google/gemma-4-e4b")
            .ask("How many seeds did we agree to run, and why?", transcript: try SummaryFixtures.transcript(),
                 notes: try SummaryFixtures.notes(), summary: nil, duration: SummaryFixtures.duration)
        print("live ask:", answer)
        #expect(!answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(answer.citedTimes.allSatisfy { $0 >= 0 && $0 <= SummaryFixtures.duration })
    }
}
