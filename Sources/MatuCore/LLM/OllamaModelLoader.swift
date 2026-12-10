import Foundation

/// Loads a model in Ollama before a summary or question, reports the context
/// it really has, and frees its memory after use.
///
/// Ollama, unlike LM Studio, cannot be told a context through its
/// OpenAI-compatible interface, and a context set through its native
/// `/api/generate` lasts only until the next `/v1` request, which reloads the
/// model with its own setting (seen with Ollama 0.40.19 on 2026-12-03). So the
/// context belongs to the Ollama model itself (`PARAMETER num_ctx` in its
/// Modelfile), and this loader reads it rather than sets it:
///
/// 1. `GET /api/ps` lists the running models with their `context_length`.
/// 2. If the model is running, its context is used as it is.
/// 3. Otherwise `POST /api/generate` with an empty prompt loads it, and
///    `/api/ps` is read again.
/// 4. The smaller of that context and the setting is returned; Matu plans
///    with it, so a meeting is split to fit and never silently cut off.
///
/// `release(model:after:)` ends a use. When the last use ends, a model this
/// loader loaded is unloaded (`POST /api/generate` with `keep_alive: 0`) after
/// the idle period. A new `prepare` during the idle period cancels the
/// unload. A model that was already running when Matu came to it is never
/// unloaded by a release.
///
/// The address is the chat `baseURL` without its trailing `/v1`.
///
/// ```swift
/// let loader = OllamaModelLoader(baseURL: URL(string: "http://localhost:11434/v1")!)
/// let context = try await loader.prepare(model: "gemma4:26b-a4b-32k", contextTokens: 32_000)
/// ```
public actor OllamaModelLoader: ModelContextPreparing, ModelMemoryEstimating {
    /// The chat address, ending in `/v1`, as in Settings.
    public nonisolated let baseURL: URL
    private let root: URL
    private let session: URLSession
    private let timeout: TimeInterval
    private let sleep: @Sendable (Duration) async -> Void
    /// The last queued step per model, so loads and unloads of one model never race.
    private var tail: [String: Task<Void, Never>] = [:]
    /// Open uses per model: successful prepares not yet released.
    private var uses: [String: Int] = [:]
    /// Models this loader loaded and has not unloaded.
    private var owned: Set<String> = []
    /// Unloads waiting out their idle period, per model.
    private var pending: [String: Task<Void, Never>] = [:]
    /// Bytes each model took when this loader last saw it loaded (`/api/ps`
    /// `size`), which includes its context and so beats the file size.
    private var loadedSize: [String: UInt64] = [:]

    /// - Parameters:
    ///   - baseURL: The chat address ending in `/v1`; a trailing slash is accepted.
    ///   - session: The URL session; inject a stub in tests.
    ///   - timeout: Seconds per request. Loading a large model can take a minute or more.
    ///   - sleep: Waits out an idle period; inject a controllable one in tests.
    public init(baseURL: URL, session: URLSession = .shared, timeout: TimeInterval = 600,
                sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.baseURL = baseURL
        self.session = session
        self.timeout = timeout
        self.sleep = sleep
        root = baseURL.lastPathComponent == "v1" ? baseURL.deletingLastPathComponent() : baseURL
    }

    /// Makes sure `model` is running and returns the context to plan with.
    ///
    /// - Parameters:
    ///   - model: The model name as Ollama lists it; a name without a tag
    ///     matches `name:latest`.
    ///   - contextTokens: The context Matu wants, in tokens.
    /// - Returns: The smaller of `contextTokens` and the context Ollama runs
    ///   the model with.
    /// - Throws: `ChatModelError.modelNotFound` when Ollama has no such model;
    ///   `.loadFailed` when Ollama refuses the load, or loads it without
    ///   listing it with a context; `.serverUnreachable`, `.http` and
    ///   `.badResponse` as for the chat client.
    public func prepare(model: String, contextTokens: Int) async throws -> Int {
        pending.removeValue(forKey: model)?.cancel()
        uses[model, default: 0] += 1
        do {
            return try await serial(model) { try await self.run(model: model, contextTokens: contextTokens) }
        } catch {
            uses[model, default: 1] -= 1
            throw error
        }
    }

    /// Ends one use of `model`; see `ModelContextPreparing.release(model:after:)`.
    public func release(model: String, after idle: Duration) async {
        guard let open = uses[model], open > 0 else { return }
        uses[model] = open - 1
        guard open == 1, owned.contains(model) else { return }
        pending.removeValue(forKey: model)?.cancel()
        if idle <= .zero {
            await unloadWhenIdle(model)
            return
        }
        pending[model] = Task {
            await self.sleep(idle)
            guard !Task.isCancelled else { return }
            await self.unloadWhenIdle(model)
        }
    }

    /// Bytes of memory loading `model` would take now; see
    /// ``ModelMemoryEstimating/memoryNeeded(model:)``.
    ///
    /// 0 when the model is already running; else the size it had when this
    /// loader last saw it loaded; else its file size from `/api/tags`, a
    /// lower bound (Gemma 4 26B: 16.8 GB on disk, 17.4 GB loaded at a 32,000
    /// context on 2026-12-09). `nil` when Ollama cannot be asked or does not
    /// have the model.
    public func memoryNeeded(model: String) async -> UInt64? {
        guard let running = try? await runningModels() else { return nil }
        if let entry = Self.find(model, in: running) {
            if let size = entry.size { loadedSize[model] = size }
            return 0
        }
        if let seen = loadedSize[model] { return seen }
        guard let data = try? await get("api/tags"),
              let list = try? JSONDecoder().decode(ModelList.self, from: data) else { return nil }
        return Self.find(model, in: list.models)?.size
    }

    /// Waits for every unload still in its idle period. For tests.
    func settle() async {
        for task in pending.values { await task.value }
    }

    private func unloadWhenIdle(_ model: String) async {
        try? await serial(model) {
            guard await self.uses[model, default: 0] == 0, await self.owned.contains(model) else { return }
            _ = try await self.post("api/generate", body: ["model": .string(model), "keep_alive": .int(0)])
            await self.forget(model)
        }
    }

    private func forget(_ model: String) { owned.remove(model) }
    private func own(_ model: String) { owned.insert(model) }

    private func serial<T: Sendable>(_ model: String,
                                     _ step: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = tail[model]
        let task = Task {
            await previous?.value
            return try await step()
        }
        tail[model] = Task { _ = try? await task.value }
        return try await task.value
    }

    private func run(model: String, contextTokens: Int) async throws -> Int {
        if let running = try await runningContext(model) {
            return min(running, contextTokens)
        }
        do {
            _ = try await post("api/generate", body: ["model": .string(model), "prompt": .string("")])
        } catch ChatModelError.http(404, _) {
            throw ChatModelError.modelNotFound(requested: model, available: try await installed())
        } catch let ChatModelError.http(_, body) {
            throw ChatModelError.loadFailed(model: model, contextTokens: contextTokens, reason: body)
        }
        own(model)
        guard let loaded = try await runningContext(model) else {
            throw ChatModelError.loadFailed(
                model: model, contextTokens: contextTokens,
                reason: "Ollama loaded the model but does not list it with a context (GET /api/ps). Update Ollama.")
        }
        return min(loaded, contextTokens)
    }

    // MARK: - Requests

    /// The context `model` is running with, or `nil` when it is not running.
    /// Also notes the model's loaded size for ``memoryNeeded(model:)``.
    private func runningContext(_ model: String) async throws -> Int? {
        guard let entry = Self.find(model, in: try await runningModels()) else { return nil }
        if let size = entry.size { loadedSize[model] = size }
        return entry.contextLength
    }

    private func runningModels() async throws -> [Entry] {
        let data = try await get("api/ps")
        guard let list = try? JSONDecoder().decode(ModelList.self, from: data) else {
            throw ChatModelError.badResponse("api/ps: " + String(String(decoding: data, as: UTF8.self).prefix(200)))
        }
        return list.models
    }

    /// A name without a tag matches `name:latest`, as in Ollama.
    private static func find(_ model: String, in entries: [Entry]) -> Entry? {
        let names = model.contains(":") ? [model] : [model, model + ":latest"]
        return entries.first { names.contains($0.name) || names.contains($0.model ?? "") }
    }

    private func installed() async throws -> [String] {
        let data = try await get("api/tags")
        guard let list = try? JSONDecoder().decode(ModelList.self, from: data) else {
            throw ChatModelError.badResponse("api/tags: " + String(String(decoding: data, as: UTF8.self).prefix(200)))
        }
        return list.models.map(\.name).sorted()
    }

    private enum Value: Encodable {
        case string(String), int(Int)
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .string(let s): try c.encode(s)
            case .int(let i): try c.encode(i)
            }
        }
    }

    private func get(_ path: String) async throws -> Data {
        var request = URLRequest(url: root.appending(path: path), timeoutInterval: timeout)
        request.httpMethod = "GET"
        return try await send(request)
    }

    private func post(_ path: String, body: [String: Value]) async throws -> Data {
        var request = URLRequest(url: root.appending(path: path), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        request.httpBody = try encoder.encode(body)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where OpenAICompatibleClient.unreachableCodes.contains(error.code) {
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

    // MARK: - Replies

    private struct ModelList: Decodable { let models: [Entry] }

    private struct Entry: Decodable {
        let name: String
        let model: String?
        let contextLength: Int?
        /// Bytes: the file in `/api/tags`, the loaded model in `/api/ps`.
        let size: UInt64?
        enum CodingKeys: String, CodingKey {
            case name, model, size
            case contextLength = "context_length"
        }
    }
}
