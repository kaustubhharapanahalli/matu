import Foundation

/// A `ChatModel` that talks to any local server speaking the OpenAI chat API:
/// LM Studio, Ollama and `mlx_lm.server`.
///
/// Endpoints used, relative to `baseURL` (which ends in `/v1`):
///
/// - `GET models` — the model IDs, in the order the server returns them.
/// - `POST chat/completions` — one non-streaming completion.
///
/// **Model check.** Before the first completion for a model, the client
/// fetches `/models` and caches the list. Later completions for a model in the
/// cached list send no extra request. A model *not* in the cached list
/// triggers one fresh fetch (the user may have loaded it since), and if it is
/// still absent the call throws `ChatModelError.modelNotFound` without sending
/// the completion. If the server rejects a completion with a 400 or 404 whose
/// body says the model is missing or not loaded, the cache is dropped, the
/// list is fetched again for the error, and `modelNotFound` is thrown. A 2xx
/// reply whose `model` field names a different model is treated the same way:
/// LM Studio answers an unknown model name with whichever model is loaded, so
/// the reply is checked rather than trusted. Another model is never
/// substituted.
///
/// ```swift
/// let client = OpenAICompatibleClient(baseURL: URL(string: "http://localhost:1234/v1")!)
/// let text = try await client.complete(ChatRequest(model: "qwen3-8b", messages: messages))
/// ```
public final class OpenAICompatibleClient: ChatModel, @unchecked Sendable {
    /// The server address, ending in `/v1`.
    public let baseURL: URL
    /// Seconds each request may take before it fails as unreachable.
    public let timeout: TimeInterval
    /// Sent as `reasoning_effort` on every completion; `nil` leaves it out.
    public let reasoningEffort: String?

    private let session: URLSession
    private let lock = NSLock()
    private var cachedModels: [String]?

    /// Creates a client for one server.
    ///
    /// - Parameters:
    ///   - baseURL: Server address ending in `/v1`, e.g. `http://localhost:1234/v1`.
    ///     A trailing slash is accepted.
    ///   - session: The URL session to send requests with. Inject one with a
    ///     stub protocol class in tests.
    ///   - timeout: Per-request timeout in seconds. The default (600) allows a
    ///     slow local model to finish a long chunk.
    ///   - reasoningEffort: Sent as `reasoning_effort` on every completion,
    ///     e.g. `"none"` to turn a reasoning model's thinking off; `nil`
    ///     (the default) sends nothing. See
    ///     ``ModelServerPreset/reasoningEffort``.
    public init(baseURL: URL, session: URLSession = .shared, timeout: TimeInterval = 600,
                reasoningEffort: String? = nil) {
        self.baseURL = baseURL
        self.session = session
        self.timeout = timeout
        self.reasoningEffort = reasoningEffort
    }

    // MARK: - ChatModel

    /// Lists the model IDs the server reports at `/models`, in server order.
    ///
    /// Also refreshes the cache used by the model check in `complete(_:)`.
    ///
    /// - Returns: Model IDs, possibly empty.
    /// - Throws: `ChatModelError.serverUnreachable` when nothing answers,
    ///   `.timedOut` when no answer comes within `timeout`,
    ///   `.http` for a non-2xx status, `.badResponse` for a body without a
    ///   `data` array of `{ "id": … }` objects. Other `URLError`s (for example
    ///   a cancelled task) are rethrown unchanged.
    public func listModels() async throws -> [String] {
        var request = URLRequest(url: endpoint("models"), timeoutInterval: timeout)
        request.httpMethod = "GET"
        let data = try await send(request)
        guard let decoded = try? JSONDecoder().decode(ModelList.self, from: data) else {
            throw ChatModelError.badResponse("models: " + Self.preview(data))
        }
        let ids = decoded.data.map(\.id)
        setCache(ids)
        return ids
    }

    /// Runs one non-streaming chat completion.
    ///
    /// - Parameters:
    ///   - request: Model, messages and sampling settings. `seed` and
    ///     `maxTokens` are left out of the body when `nil`.
    /// - Returns: `choices[0].message.content` with reasoning removed by
    ///   `ReasoningStripper`.
    /// - Throws: `ChatModelError.modelNotFound` when the model is not served,
    ///   or the reply came from a different model (see the type's discussion
    ///   of when this is checked);
    ///   `.serverUnreachable`, `.timedOut`, `.http` as for `listModels()`;
    ///   `.answerCutOff` when the server stopped the answer at the token
    ///   limit; `.badResponse` when the body cannot be decoded, has no
    ///   choices, has `null` content, or holds only reasoning and no answer.
    public func complete(_ request: ChatRequest) async throws -> String {
        try await ensureServed(request.model)

        var urlRequest = URLRequest(url: endpoint("chat/completions"), timeoutInterval: timeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try Self.encodeBody(request, reasoningEffort: reasoningEffort)

        let data: Data
        do {
            data = try await send(urlRequest)
        } catch let ChatModelError.http(status, body) where Self.indicatesModelMissing(status: status, body: body) {
            setCache(nil)
            let available = (try? await listModels()) ?? []
            throw ChatModelError.modelNotFound(requested: request.model, available: available)
        } catch let ChatModelError.http(status, body) {
            if let size = Self.contextOverflow(status: status, body: body) {
                throw ChatModelError.contextExceeded(serverContext: size)
            }
            throw ChatModelError.http(status: status, body: body)
        }

        guard let decoded = try? JSONDecoder().decode(Completion.self, from: data) else {
            throw ChatModelError.badResponse("chat/completions: " + Self.preview(data))
        }
        if let served = decoded.model, served != request.model {
            // LM Studio answers an unknown model name with whatever model is
            // loaded (observed 2026-11-30). Never accept a substitute.
            setCache(nil)
            let available = (try? await listModels()) ?? []
            throw ChatModelError.modelNotFound(requested: request.model, available: available)
        }
        guard let first = decoded.choices.first else {
            throw ChatModelError.badResponse("chat/completions: no choices")
        }
        // Checked before the content: a cut-off answer may be empty (all
        // reasoning) or half-written, and either way is not the answer.
        if first.finishReason == "length" {
            throw ChatModelError.answerCutOff(maxTokens: request.maxTokens)
        }
        guard let content = first.message.content else {
            throw ChatModelError.badResponse("chat/completions: message content is null")
        }
        let answer = ReasoningStripper.strip(content)
        if answer.isEmpty {
            throw ChatModelError.badResponse("chat/completions: no answer text after removing reasoning")
        }
        return answer
    }

    // MARK: - Request body

    /// Encodes `request` as the JSON body for `/chat/completions`, with sorted
    /// keys and unescaped slashes, so the same request always gives the same
    /// bytes.
    static func encodeBody(_ request: ChatRequest, reasoningEffort: String? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Body(request, reasoningEffort: reasoningEffort))
    }

    private struct Body: Encodable {
        let model: String
        let messages: [ChatMessage]
        let temperature: Double
        let seed: Int?
        let maxTokens: Int?
        let reasoningEffort: String?
        let stream = false

        init(_ r: ChatRequest, reasoningEffort: String?) {
            self.reasoningEffort = reasoningEffort
            model = r.model
            messages = r.messages
            temperature = r.temperature
            seed = r.seed
            maxTokens = r.maxTokens
        }

        enum CodingKeys: String, CodingKey {
            case model, messages, temperature, seed, stream
            case maxTokens = "max_tokens"
            case reasoningEffort = "reasoning_effort"
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(model, forKey: .model)
            try c.encode(messages, forKey: .messages)
            try c.encode(temperature, forKey: .temperature)
            try c.encodeIfPresent(seed, forKey: .seed)
            try c.encodeIfPresent(maxTokens, forKey: .maxTokens)
            try c.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
            try c.encode(stream, forKey: .stream)
        }
    }

    // MARK: - Responses

    private struct ModelList: Decodable {
        struct Item: Decodable { let id: String }
        let data: [Item]
    }

    private struct Completion: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
            /// Why generation stopped; `length` means the token limit.
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case message
                case finishReason = "finish_reason"
            }
        }
        /// The model that actually answered. Optional: not every server sends it.
        let model: String?
        let choices: [Choice]
    }

    // MARK: - Model check

    private func ensureServed(_ model: String) async throws {
        if let cached = getCache(), cached.contains(model) { return }
        let fresh = try await listModels()
        guard fresh.contains(model) else {
            throw ChatModelError.modelNotFound(requested: model, available: fresh)
        }
    }

    private func getCache() -> [String]? {
        lock.lock(); defer { lock.unlock() }
        return cachedModels
    }

    private func setCache(_ models: [String]?) {
        lock.lock(); cachedModels = models; lock.unlock()
    }

    /// Whether an error response says the requested model is missing or not
    /// loaded. Only 400 and 404 qualify. Matches an OpenAI-style
    /// `model_not_found` code, or a message mentioning "model" together with
    /// "not found", "not loaded", "no models loaded" or "does not exist".
    ///
    /// The exact LM Studio and Ollama wording is unverified; the phrases are
    /// deliberately broad, and a miss falls back to `.http`, which is still an
    /// error, never a substitution.
    static func indicatesModelMissing(status: Int, body: String) -> Bool {
        guard status == 400 || status == 404 else { return false }
        let text = body.lowercased()
        if text.contains("model_not_found") { return true }
        guard text.contains("model") else { return false }
        return ["not found", "not loaded", "no models loaded", "does not exist"]
            .contains { text.contains($0) }
    }

    /// Whether an error response says the request was longer than the
    /// model's loaded context, and if so the context size it names.
    ///
    /// - Returns: `nil` when the response is not a context overflow;
    ///   `.some(size)` when it is, where `size` is the context the server
    ///   names (`n_ctx: 4096` from LM Studio, "maximum context length is 8192"
    ///   in the OpenAI wording) or `nil` when it names none.
    ///
    /// Only a 400 qualifies. LM Studio's wording was observed on 2026-12-01;
    /// the OpenAI wording is matched as well, since other servers copy it.
    /// Ollama's and mlx_lm.server's wording is unverified; a miss stays `.http`,
    /// which is still an error.
    static func contextOverflow(status: Int, body: String) -> Int?? {
        guard status == 400 else { return nil }
        let text = body.lowercased()
        let namesContext = ["context length", "context window", "n_ctx"].contains { text.contains($0) }
        let saysTooLong = ["greater than", "exceed", "maximum context", "too long", "n_keep"].contains { text.contains($0) }
        guard namesContext && saysTooLong else { return nil }
        for pattern in [#"n_ctx:\s*(\d+)"#, #"maximum context length is (\d+)"#] {
            if let match = text.firstMatch(of: try! Regex(pattern)),
               let range = match.output[1].range, let size = Int(text[range]) {
                return .some(size)
            }
        }
        return .some(nil)
    }

    // MARK: - Transport

    private func endpoint(_ path: String) -> URL {
        baseURL.appending(path: path)
    }

    /// URL error codes that mean "nothing answered at this address".
    static let unreachableCodes: Set<URLError.Code> = [
        .cannotConnectToHost, .timedOut, .cannotFindHost,
        .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed,
    ]

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            // Checked first: a timeout is in unreachableCodes for the model
            // loaders, but here the server usually connected and is still
            // generating (seen with Ollama on 2026-12-03).
            throw ChatModelError.timedOut(baseURL, seconds: request.timeoutInterval)
        } catch let error as URLError where Self.unreachableCodes.contains(error.code) {
            throw ChatModelError.serverUnreachable(baseURL)
        }
        guard let http = response as? HTTPURLResponse else {
            throw ChatModelError.badResponse("not an HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ChatModelError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        return data
    }

    private static func preview(_ data: Data) -> String {
        String(String(decoding: data, as: UTF8.self).prefix(200))
    }
}
