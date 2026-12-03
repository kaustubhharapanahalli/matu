import Foundation
import Testing
import MatuCore

/// Functional and live tests for the chat model client block
///. These use only the public API.
@Suite("ChatModelClient functional")
struct ChatModelClientFunctionalTests {
    @Test("Probe, pick the chosen model, complete: reasoning stripped end to end")
    func stubbedConversation() async throws {
        let reply = """
        <think>
        The user wants a summary with an Overview section.
        I should be brief.
        </think>

        ## Overview
        The team agreed to ship on Friday.
        """
        let server = StubServer(models: ["google/gemma-4-26b-a4b", "google/gemma-4-e4b",
                                         "text-embedding-nomic-embed-text-v1.5"],
                                content: reply)

        // Settings: "Test connection".
        let probe = await ModelServerProbe.probe(server.baseURL, session: server.session)
        #expect(probe.isReachable)
        #expect(probe.models.contains("google/gemma-4-e4b"))

        // Pipeline: summarise with the model the user chose, by name.
        let model: any ChatModel = OpenAICompatibleClient(baseURL: server.baseURL, session: server.session)
        let text = try await model.complete(ChatRequest(
            model: "google/gemma-4-e4b",
            messages: [ChatMessage(role: .system, content: "Summarise."),
                       ChatMessage(role: .user, content: "Transcript…")]))

        #expect(text == "## Overview\nThe team agreed to ship on Friday.")
        #expect(server.received.map { "\($0.method) \($0.url.path)" } == [
            "GET /v1/models", // probe
            "GET /v1/models", // model check by the new client
            "POST /v1/chat/completions",
        ])
        let body = try #require(server.received.last?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "google/gemma-4-e4b")
    }

    // MARK: Live (MATU_LIVE=1)

    static let live = ProcessInfo.processInfo.environment["MATU_LIVE"] == "1"
    static let lmStudio = URL(string: "http://localhost:1234/v1")!
    static let liveModel = "google/gemma-4-e4b"

    @Test("Live: LM Studio answers and google/gemma-4-e4b completes a tiny prompt",
          .enabled(if: live, "needs LM Studio at localhost:1234 with google/gemma-4-e4b; set MATU_LIVE=1"))
    func liveCompletion() async throws {
        let probe = await ModelServerProbe.probe(Self.lmStudio)
        print("live probe:", probe)
        let models = probe.models
        try #require(probe.isReachable)
        try #require(models.contains(Self.liveModel), "\(Self.liveModel) not listed: \(models)")

        let client = OpenAICompatibleClient(baseURL: Self.lmStudio)
        let text = try await client.complete(ChatRequest(
            model: Self.liveModel,
            messages: [ChatMessage(role: .user, content: "Reply with the single word: ready")],
            temperature: 0, seed: 42, maxTokens: 64))
        print("live completion:", text)
        // Structure only, never the exact words (DEVELOPMENT.md, test tiers).
        #expect(!text.isEmpty)
        #expect(!text.contains("<think>") && !text.contains("</think>"))
    }

    @Test("Live: an unknown model is modelNotFound, never substituted",
          .enabled(if: live, "needs LM Studio at localhost:1234; set MATU_LIVE=1"))
    func liveUnknownModel() async throws {
        let client = OpenAICompatibleClient(baseURL: Self.lmStudio)
        do {
            _ = try await client.complete(ChatRequest(
                model: "no-such-model",
                messages: [ChatMessage(role: .user, content: "hi")], maxTokens: 8))
            Issue.record("expected modelNotFound")
        } catch let ChatModelError.modelNotFound(requested, available) {
            print("live modelNotFound:", requested, available)
            #expect(requested == "no-such-model")
            #expect(available.contains(Self.liveModel))
        }
    }

    /// LM Studio answers an unknown model in one of two ways (both seen
    /// 2026-11-30): with no model loaded, HTTP 400 "No models loaded…"; with a
    /// model loaded, HTTP 200 from the loaded model. This sends the request
    /// raw (bypassing the client's pre-check), then replays the server's real
    /// reply through a stub that lists the model, so the client's own handling
    /// of that reply is what is tested. Either state must end in modelNotFound.
    @Test("Live: LM Studio's real reply to an unknown model is caught as modelNotFound",
          .enabled(if: live, "needs LM Studio at localhost:1234; set MATU_LIVE=1"))
    func liveErrorBodyRecognised() async throws {
        var request = URLRequest(url: Self.lmStudio.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"model":"no-such-model","messages":[{"role":"user","content":"hi"}],"max_tokens":8,"stream":false}"#.utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let body = String(decoding: data, as: UTF8.self)
        print("live unknown-model reply status:", status, "body:", body)

        let replay = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["no-such-model"]))
                : .json(status: status, body: body)
        }
        let client = OpenAICompatibleClient(baseURL: replay.baseURL, session: replay.session)
        await #expect {
            try await client.complete(ChatRequest(
                model: "no-such-model", messages: [ChatMessage(role: .user, content: "hi")], maxTokens: 8))
        } throws: { error in
            if case ChatModelError.modelNotFound(requested: "no-such-model", _) = error { return true }
            return false
        }
    }
}
