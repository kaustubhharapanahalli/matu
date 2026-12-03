import Foundation
import Testing
import MatuCore

/// Functional and live tests for Ollama as the model server: the loader and
/// the chat client together, as a summary uses them.
@Suite("Ollama functional")
struct OllamaFunctionalTests {
    static let model = "gemma4:26b-a4b-32k"

    @Test("Prepare, complete, release: the context comes from Ollama, the thinking is dropped, the model is freed")
    func stubbedSummaryUse() async throws {
        let running = OllamaModelLoaderTests.Running()
        let server = StubServer(baseURLs: [URL(string: "http://ollama-\(UUID().uuidString.lowercased()).test:11434/v1")!]) { req in
            switch req.url.path {
            case "/api/ps":
                let items = running.all.map { #"{"name":"\#($0.key)","model":"\#($0.key)","context_length":\#($0.value)}"# }
                return .json(status: 200, body: #"{"models":[\#(items.joined(separator: ","))]}"#)
            case "/api/generate":
                let body = (try? JSONSerialization.jsonObject(with: req.body ?? Data())) as? [String: Any]
                if body?["keep_alive"] as? Int == 0 { running.clear(Self.model) } else { running.set(Self.model, 32_000) }
                return .json(status: 200, body: #"{"done":true}"#)
            case "/v1/models":
                return .json(status: 200, body: StubServer.modelsJSON([Self.model, "gemma4:12b"]))
            case "/v1/chat/completions":
                // Ollama returns Gemma's thinking in its own field, beside the answer.
                return .json(status: 200, body: #"""
                {"model":"gemma4:26b-a4b-32k","choices":[{"index":0,"finish_reason":"stop",
                 "message":{"role":"assistant","content":"## Overview\nShip on Friday.","reasoning":"The user wants..."}}]}
                """#)
            default:
                return .json(status: 404, body: "404 page not found")
            }
        }
        let loader = OllamaModelLoader(baseURL: server.baseURL, session: server.session)
        let client = OpenAICompatibleClient(baseURL: server.baseURL, session: server.session)

        let context = try await loader.prepare(model: Self.model, contextTokens: 32_000)
        let text = try await client.complete(ChatRequest(
            model: Self.model, messages: [ChatMessage(role: .user, content: "Summarise.")]))
        await loader.release(model: Self.model, after: .zero)

        #expect(context == 32_000)
        #expect(text == "## Overview\nShip on Friday.")
        #expect(running.all.isEmpty)
    }

    // MARK: Live (MATU_LIVE=1)

    static let live = ProcessInfo.processInfo.environment["MATU_LIVE"] == "1"
    static let ollama = ModelServerPreset.ollama.defaultBaseURL!

    @Test("Live: Ollama loads gemma4:26b-a4b-32k at 32,000, answers, and frees it",
          .enabled(if: live, "needs Ollama at localhost:11434 with gemma4:26b-a4b-32k; set MATU_LIVE=1"))
    func liveOllama() async throws {
        let loader = OllamaModelLoader(baseURL: Self.ollama)
        let context = try await loader.prepare(model: Self.model, contextTokens: 32_000)
        let text = try await OpenAICompatibleClient(baseURL: Self.ollama).complete(ChatRequest(
            model: Self.model,
            messages: [ChatMessage(role: .user, content: "Reply with the single word: ready")],
            maxTokens: 800))
        await loader.release(model: Self.model, after: .zero)
        print("live ollama context:", context, "answer:", text)
        #expect(context == 32_000)
        #expect(!text.isEmpty)
        #expect(!text.contains("<think>"))
    }
}
