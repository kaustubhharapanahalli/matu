import Foundation
import Testing
@testable import MatuCore

/// Unit and guard tests for `OpenAICompatibleClient`
///. All traffic goes to `StubServer`.
@Suite("OpenAICompatibleClient")
struct OpenAICompatibleClientTests {
    private func sampleRequest(model: String = "qwen3-8b", seed: Int? = 42,
                               maxTokens: Int? = 256) -> ChatRequest {
        ChatRequest(model: model,
                    messages: [ChatMessage(role: .system, content: "Be brief. Use a/b."),
                               ChatMessage(role: .user, content: "Hi")],
                    temperature: 0, seed: seed, maxTokens: maxTokens)
    }

    private func client(_ server: StubServer, timeout: TimeInterval = 600) -> OpenAICompatibleClient {
        OpenAICompatibleClient(baseURL: server.baseURL, session: server.session, timeout: timeout)
    }

    private func completionPosts(_ server: StubServer) -> [StubServer.Received] {
        server.received.filter { $0.url.path.hasSuffix("/chat/completions") }
    }

    private func modelGets(_ server: StubServer) -> [StubServer.Received] {
        server.received.filter { $0.url.path.hasSuffix("/models") }
    }

    // MARK: listModels

    @Test("listModels sends GET {base}/models and keeps the server's order")
    func listModelsOrder() async throws {
        let server = StubServer(models: ["zeta", "alpha", "mid"])
        let models = try await client(server).listModels()
        #expect(models == ["zeta", "alpha", "mid"])
        #expect(server.received.count == 1)
        #expect(server.received[0].method == "GET")
        #expect(server.received[0].url.path == "/v1/models")
    }

    @Test("A base URL with a trailing slash still hits /v1/models")
    func trailingSlash() async throws {
        let server = StubServer(models: ["a"])
        let base = URL(string: server.baseURL.absoluteString + "/")!
        _ = try await OpenAICompatibleClient(baseURL: base, session: server.session).listModels()
        #expect(server.received[0].url.path == "/v1/models")
    }

    @Test("An empty model list is returned as empty, not an error")
    func emptyModelList() async throws {
        let server = StubServer(models: [])
        #expect(try await client(server).listModels() == [])
    }

    // MARK: complete — request shape

    @Test("complete POSTs the exact JSON body to {base}/chat/completions")
    func exactRequestBody() async throws {
        let server = StubServer(models: ["qwen3-8b"])
        _ = try await client(server).complete(sampleRequest())
        let posts = completionPosts(server)
        #expect(posts.count == 1)
        #expect(posts[0].method == "POST")
        #expect(posts[0].url.path == "/v1/chat/completions")
        #expect(posts[0].headers["Content-Type"] == "application/json")
        let body = String(decoding: posts[0].body ?? Data(), as: UTF8.self)
        #expect(body == #"{"max_tokens":256,"messages":[{"content":"Be brief. Use a/b.","role":"system"},{"content":"Hi","role":"user"}],"model":"qwen3-8b","seed":42,"stream":false,"temperature":0}"#)
    }

    @Test("seed and max_tokens are omitted when nil")
    func nilFieldsOmitted() async throws {
        let server = StubServer(models: ["qwen3-8b"])
        _ = try await client(server).complete(sampleRequest(seed: nil, maxTokens: nil))
        let body = String(decoding: completionPosts(server)[0].body ?? Data(), as: UTF8.self)
        #expect(body == #"{"messages":[{"content":"Be brief. Use a/b.","role":"system"},{"content":"Hi","role":"user"}],"model":"qwen3-8b","stream":false,"temperature":0}"#)
    }

    @Test("A client made with a reasoning effort sends it as reasoning_effort on every completion")
    func reasoningEffortSent() async throws {
        let server = StubServer(models: ["qwen3-8b"])
        let c = OpenAICompatibleClient(baseURL: server.baseURL, session: server.session, reasoningEffort: "none")
        _ = try await c.complete(sampleRequest())
        _ = try await c.complete(sampleRequest(seed: nil, maxTokens: nil))
        let bodies = completionPosts(server).map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
        #expect(bodies == [
            #"{"max_tokens":256,"messages":[{"content":"Be brief. Use a/b.","role":"system"},{"content":"Hi","role":"user"}],"model":"qwen3-8b","reasoning_effort":"none","seed":42,"stream":false,"temperature":0}"#,
            #"{"messages":[{"content":"Be brief. Use a/b.","role":"system"},{"content":"Hi","role":"user"}],"model":"qwen3-8b","reasoning_effort":"none","stream":false,"temperature":0}"#,
        ])
    }

    @Test("guard: without a reasoning effort the field is left out, so other servers see no unknown option")
    func reasoningEffortOmitted() throws {
        let body = String(decoding: try OpenAICompatibleClient.encodeBody(sampleRequest()), as: UTF8.self)
        #expect(!body.contains("reasoning_effort"))
    }

    @Test("Only Ollama turns reasoning off; the other presets send nothing")
    func presetReasoning() {
        #expect(ModelServerPreset.ollama.reasoningEffort == "none")
        for preset in ModelServerPreset.allCases where preset != .ollama {
            #expect(preset.reasoningEffort == nil, "\(preset)")
        }
    }

    @Test("The same request encodes to byte-identical bodies")
    func determinism() async throws {
        let server = StubServer(models: ["qwen3-8b"])
        let c = client(server)
        _ = try await c.complete(sampleRequest())
        _ = try await c.complete(sampleRequest())
        let posts = completionPosts(server)
        #expect(posts.count == 2)
        #expect(posts[0].body != nil)
        #expect(posts[0].body == posts[1].body)
        #expect(try OpenAICompatibleClient.encodeBody(sampleRequest())
            == OpenAICompatibleClient.encodeBody(sampleRequest()))
    }

    @Test("The configured timeout is set on every request")
    func timeoutApplied() async throws {
        let server = StubServer(models: ["qwen3-8b"])
        _ = try await client(server, timeout: 42).complete(sampleRequest())
        #expect(server.received.count == 2)
        #expect(server.received.allSatisfy { $0.timeout == 42 })
    }

    @Test("complete returns the assistant content with reasoning removed")
    func returnsStrippedContent() async throws {
        let server = StubServer(models: ["qwen3-8b"], content: "<think>hmm</think>\n\nHello there.")
        #expect(try await client(server).complete(sampleRequest()) == "Hello there.")
    }

    // MARK: Guard — server unreachable

    @Test("Connection failures map to serverUnreachable(baseURL)",
          arguments: [URLError.Code.cannotConnectToHost, .cannotFindHost,
                      .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed])
    func unreachableStubbed(code: URLError.Code) async throws {
        let server = StubServer { _ in .failure(code) }
        let c = client(server)
        await #expect(throws: ChatModelError.serverUnreachable(server.baseURL)) {
            try await c.listModels()
        }
        await #expect(throws: ChatModelError.serverUnreachable(server.baseURL)) {
            try await c.complete(sampleRequest())
        }
    }

    @Test("A timeout maps to timedOut(baseURL, seconds), not serverUnreachable")
    func timeoutIsNotUnreachable() async throws {
        // A local server that accepted the connection and then never
        // answered (a model generating without end) is not "offline".
        let server = StubServer { _ in .failure(.timedOut) }
        let c = client(server, timeout: 42)
        await #expect(throws: ChatModelError.timedOut(server.baseURL, seconds: 42)) {
            try await c.listModels()
        }
        await #expect(throws: ChatModelError.timedOut(server.baseURL, seconds: 42)) {
            try await c.complete(sampleRequest())
        }
    }

    @Test("A real localhost port with nothing listening maps to serverUnreachable")
    func unreachableRealPort() async throws {
        let base = URL(string: "http://127.0.0.1:1/v1")!
        let c = OpenAICompatibleClient(baseURL: base, session: URLSession(configuration: .ephemeral),
                                       timeout: 5)
        await #expect(throws: ChatModelError.serverUnreachable(base)) {
            try await c.listModels()
        }
    }

    // MARK: Guard — non-2xx

    @Test("A non-2xx models response maps to http(status, body)")
    func httpErrorOnModels() async throws {
        let server = StubServer { _ in .json(status: 500, body: #"{"error":"boom"}"#) }
        await #expect(throws: ChatModelError.http(status: 500, body: #"{"error":"boom"}"#)) {
            try await client(server).listModels()
        }
    }

    @Test("A non-2xx completion response unrelated to the model or its context maps to http(status, body)")
    func httpErrorOnCompletion() async throws {
        let body = #"{"error":{"message":"temperature must be between 0 and 2","type":"invalid_request_error"}}"#
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["qwen3-8b"]))
                : .json(status: 400, body: body)
        }
        await #expect(throws: ChatModelError.http(status: 400, body: body)) {
            try await client(server).complete(sampleRequest())
        }
    }

    // MARK: Guard — bad 2xx body

    @Test("An undecodable models body maps to badResponse")
    func badModelsBody() async throws {
        let server = StubServer { _ in .json(status: 200, body: "<html>not json</html>") }
        await #expect {
            try await client(server).listModels()
        } throws: { ($0 as? ChatModelError)?.isBadResponse == true }
    }

    @Test("Completion bodies that are not usable map to badResponse",
          arguments: [
              "not json",
              #"{"choices":[]}"#,
              #"{"choices":[{"index":0,"message":{"role":"assistant","content":null}}]}"#,
              StubServer.completionJSON("<think>only reasoning, cut off"),
              // LM Studio answers an unknown path with HTTP 200 and this body (captured 2026-11-30).
              #"{"error":"Unexpected endpoint or method. (POST /v1/chat/completions)"}"#,
          ])
    func badCompletionBody(body: String) async throws {
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["qwen3-8b"]))
                : .json(status: 200, body: body)
        }
        await #expect {
            try await client(server).complete(sampleRequest())
        } throws: { ($0 as? ChatModelError)?.isBadResponse == true }
    }

    // MARK: Guard — model not found, never substituted

    @Test("A model the server does not list fails with modelNotFound and nothing is POSTed")
    func modelNotListed() async throws {
        let server = StubServer(models: ["llama-3.2-3b", "gemma-3-4b"])
        await #expect(throws: ChatModelError.modelNotFound(requested: "qwen3-8b",
                                                           available: ["llama-3.2-3b", "gemma-3-4b"])) {
            try await client(server).complete(sampleRequest())
        }
        #expect(completionPosts(server).isEmpty)
    }

    @Test("The model list is fetched once and reused while the model is in it")
    func modelListCached() async throws {
        let server = StubServer(models: ["qwen3-8b"])
        let c = client(server)
        _ = try await c.complete(sampleRequest())
        _ = try await c.complete(sampleRequest())
        _ = try await c.complete(sampleRequest())
        #expect(modelGets(server).count == 1)
        #expect(completionPosts(server).count == 3)
    }

    @Test("A model missing from the cached list is re-checked before failing")
    func cacheMissRefetches() async throws {
        let loaded = LockedBox(["llama-3.2-3b"])
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(loaded.value))
                : .json(status: 200, body: StubServer.completionJSON("done"))
        }
        let c = client(server)
        _ = try await c.complete(sampleRequest(model: "llama-3.2-3b"))
        loaded.value = ["llama-3.2-3b", "qwen3-8b"] // user loads a second model
        #expect(try await c.complete(sampleRequest(model: "qwen3-8b")) == "done")
        #expect(modelGets(server).count == 2)
    }

    @Test("An LM Studio-style 'model not loaded' error on completion maps to modelNotFound",
          arguments: [
              (404, #"{"error":{"message":"Model \"qwen3-8b\" not found. Please specify a valid model.","type":"invalid_request_error","param":"model","code":"model_not_found"}}"#),
              // Captured verbatim from LM Studio (localhost:1234), 2026-11-30, with no model loaded.
              (400, #"{"error":{"message":"No models loaded. Please load a model in the developer page or use the 'lms load' command.","type":"invalid_request_error","param":"model","code":null}}"#),
              (404, #"{"error":{"message":"model \"qwen3-8b\" not found, try pulling it first","type":"api_error","param":null,"code":null}}"#),
          ])
    func modelUnloadedMidSession(status: Int, body: String) async throws {
        let listed = LockedBox(["qwen3-8b"])
        let server = StubServer { req in
            if req.url.path.hasSuffix("/models") {
                return .json(status: 200, body: StubServer.modelsJSON(listed.value))
            }
            // Listed at check time, unloaded by the time the completion runs.
            listed.value = ["gemma-3-4b"]
            return .json(status: status, body: body)
        }
        await #expect(throws: ChatModelError.modelNotFound(requested: "qwen3-8b", available: ["gemma-3-4b"])) {
            try await client(server).complete(sampleRequest())
        }
        // One check before the POST, one fresh listing after the error.
        #expect(modelGets(server).count == 2)
        #expect(completionPosts(server).count == 1)
    }

    /// LM Studio's real reply (2026-11-30) to `"model":"no-such-model"` while
    /// google/gemma-4-e4b was loaded: HTTP 200, answered by the loaded model.
    static let lmStudioSubstitutedBody = #"""
    {"id":"chatcmpl-6bzme2c30xocmpo6rk64f7","object":"chat.completion","created":1796077568,
     "model":"google/gemma-4-e4b",
     "choices":[{"index":0,"message":{"role":"assistant","content":"","reasoning_content":"\nThinking Process:\n\n","tool_calls":[]},"logprobs":null,"finish_reason":"length"}],
     "usage":{"prompt_tokens":17,"completion_tokens":8,"total_tokens":25,"completion_tokens_details":{"reasoning_tokens":5}},
     "stats":{},"system_fingerprint":"google/gemma-4-e4b"}
    """#

    @Test("A 2xx answer from a different model than requested is modelNotFound, never accepted")
    func substitutionDetected() async throws {
        let listed = LockedBox(["no-such-model", "google/gemma-4-e4b"])
        let server = StubServer { req in
            if req.url.path.hasSuffix("/models") {
                return .json(status: 200, body: StubServer.modelsJSON(listed.value))
            }
            listed.value = ["google/gemma-4-e4b"] // unloaded between check and POST
            return .json(status: 200, body: Self.lmStudioSubstitutedBody)
        }
        await #expect(throws: ChatModelError.modelNotFound(requested: "no-such-model",
                                                           available: ["google/gemma-4-e4b"])) {
            try await client(server).complete(sampleRequest(model: "no-such-model"))
        }
    }

    @Test("A reply whose model field matches the request is accepted")
    func matchingModelFieldAccepted() async throws {
        let body = #"{"model":"qwen3-8b","choices":[{"index":0,"message":{"role":"assistant","content":"Hi."}}]}"#
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["qwen3-8b"]))
                : .json(status: 200, body: body)
        }
        #expect(try await client(server).complete(sampleRequest()) == "Hi.")
    }

    // The token-limit case was badResponse until 2026-12-03; it is now the
    // specific answerCutOff, which tells the user why.
    @Test("Empty content with reasoning in reasoning_content (token limit hit) is answerCutOff")
    func reasoningContentOnly() async throws {
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["google/gemma-4-e4b"]))
                : .json(status: 200, body: Self.lmStudioSubstitutedBody)
        }
        await #expect(throws: ChatModelError.answerCutOff(maxTokens: 256)) {
            try await client(server).complete(sampleRequest(model: "google/gemma-4-e4b"))
        }
    }

    @Test("An answer the server stopped at the token limit is answerCutOff, never returned as complete",
          arguments: [256, nil] as [Int?])
    func cutOffAnswer(maxTokens: Int?) async throws {
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["qwen3-8b"]))
                : .json(status: 200, body: StubServer.completionJSON("the the the the", model: "qwen3-8b",
                                                                      finishReason: "length"))
        }
        await #expect(throws: ChatModelError.answerCutOff(maxTokens: maxTokens)) {
            try await client(server).complete(sampleRequest(maxTokens: maxTokens))
        }
    }

    @Test("A finish_reason other than length, or none at all, is accepted",
          arguments: ["stop", "eos", nil] as [String?])
    func otherFinishReasons(reason: String?) async throws {
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["qwen3-8b"]))
                : .json(status: 200, body: StubServer.completionJSON("Done.", model: "qwen3-8b", finishReason: reason))
        }
        #expect(try await client(server).complete(sampleRequest()) == "Done.")
    }

    @Test("Model-missing body detection")
    func detection() {
        #expect(OpenAICompatibleClient.indicatesModelMissing(
            status: 404, body: #"{"error":{"code":"model_not_found"}}"#))
        #expect(OpenAICompatibleClient.indicatesModelMissing(
            status: 400, body: #"{"error":"No models loaded."}"#))
        #expect(!OpenAICompatibleClient.indicatesModelMissing(
            status: 500, body: #"{"error":"model not found"}"#))
        #expect(!OpenAICompatibleClient.indicatesModelMissing(
            status: 404, body: "Not Found"))
        #expect(!OpenAICompatibleClient.indicatesModelMissing(
            status: 400, body: #"{"error":"Context length exceeded for model"}"#))
    }

    // MARK: Guard — request longer than the loaded context

    /// LM Studio's reply on 2026-12-01 for a 6,314-token prompt to a model
    /// loaded with 4,096 tokens, word for word.
    static let lmStudioOverflow = #"{"error":"The number of tokens to keep from the initial prompt is greater than the context length (n_keep: 6314>= n_ctx: 4096). Try to load the model with a larger context length, or provide a shorter input."}"#

    @Test("LM Studio's context overflow maps to contextExceeded with the loaded size")
    func lmStudioContextOverflow() async throws {
        let server = StubServer { req in
            req.url.path.hasSuffix("/models")
                ? .json(status: 200, body: StubServer.modelsJSON(["qwen3-8b"]))
                : .json(status: 400, body: Self.lmStudioOverflow)
        }
        await #expect(throws: ChatModelError.contextExceeded(serverContext: 4096)) {
            _ = try await client(server).complete(sampleRequest())
        }
        #expect(completionPosts(server).count == 1)
    }

    @Test("Context-overflow body detection")
    func contextOverflowDetection() {
        #expect(OpenAICompatibleClient.contextOverflow(status: 400, body: Self.lmStudioOverflow) == .some(4096))
        // Overflow named without a size: detected, size unknown.
        #expect(OpenAICompatibleClient.contextOverflow(
            status: 400, body: #"{"error":"Context length exceeded for model"}"#) == .some(nil))
        #expect(OpenAICompatibleClient.contextOverflow(
            status: 400, body: #"{"error":{"message":"This model's maximum context length is 8192 tokens. However, your messages resulted in 9000 tokens."}}"#) == .some(8192))
        // Not an overflow: other 400s, and overflow words on a non-400.
        #expect(OpenAICompatibleClient.contextOverflow(status: 400, body: #"{"error":"No models loaded."}"#) == nil)
        #expect(OpenAICompatibleClient.contextOverflow(status: 500, body: Self.lmStudioOverflow) == nil)
    }
}

/// A lock-protected mutable value for handlers that change during a test.
final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ v: T) { _value = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

extension ChatModelError {
    var isBadResponse: Bool {
        if case .badResponse = self { return true }
        return false
    }
}
