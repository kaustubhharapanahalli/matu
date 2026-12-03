import Foundation

/// Loads a model in LM Studio with the context Matu plans for, through LM
/// Studio's own REST interface.
///
/// LM Studio loads a model on first use with its own default context, which
/// was 4,096 tokens on 2026-12-01, whatever Matu's setting says. A meeting
/// split for an 8,000-token context then fails with HTTP 400. This loader
/// closes that gap before each summary or question:
///
/// 1. `GET /api/v1/models` lists the models, each with its
///    `max_context_length` and `loaded_instances[].config.context_length`.
/// 2. The target is the requested context, capped at the model's maximum.
/// 3. If an instance is loaded with at least the target, nothing is sent.
/// 4. Otherwise every smaller instance of the model is unloaded
///    (`POST /api/v1/models/unload`), and the model is loaded
///    (`POST /api/v1/models/load`) with `context_length` set to the target and
///    `echo_load_config` on.
/// 5. The context LM Studio reports back is returned; Matu plans with it.
///
/// `release(model:after:)` ends a use. When the last use ends, the instance
/// this loader loaded is unloaded (`POST /api/v1/models/unload`) after the
/// idle period, so the memory is free for other work. A new `prepare` during
/// the idle period cancels the unload. An instance that was loaded before
/// Matu came to it is never unloaded by a release.
///
/// Endpoints and fields follow lmstudio.ai/docs/developer/rest (list, load,
/// unload), read 2026-12-01. The address is the chat `baseURL` without its
/// trailing `/v1`.
///
/// ```swift
/// let loader = LMStudioModelLoader(baseURL: URL(string: "http://localhost:1234/v1")!)
/// let context = try await loader.prepare(model: "google/gemma-4-26b-a4b", contextTokens: 32_000)
/// ```
public actor LMStudioModelLoader: ModelContextPreparing {
    /// The chat address, ending in `/v1`, as in Settings.
    public nonisolated let baseURL: URL
    private let root: URL
    private let session: URLSession
    private let timeout: TimeInterval
    private let sleep: @Sendable (Duration) async -> Void
    /// The last queued request step per model. Loads and unloads of one model
    /// run strictly one after another, so two meetings summarised together
    /// never load the model twice, and an unload never races a load.
    private var tail: [String: Task<Void, Never>] = [:]
    /// Open uses per model: successful prepares not yet released.
    private var uses: [String: Int] = [:]
    /// The instance id of each model this loader loaded and has not unloaded.
    private var owned: [String: String] = [:]
    /// Unloads waiting out their idle period, per model.
    private var pending: [String: Task<Void, Never>] = [:]

    /// - Parameters:
    ///   - baseURL: The chat address ending in `/v1`; a trailing slash is accepted.
    ///   - session: The URL session; inject a stub in tests.
    ///   - timeout: Seconds per request. Loading a large model can take a
    ///     minute or more, so the default is generous.
    ///   - sleep: Waits out an idle period; inject a controllable one in tests.
    public init(baseURL: URL, session: URLSession = .shared, timeout: TimeInterval = 600,
                sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.baseURL = baseURL
        self.session = session
        self.timeout = timeout
        self.sleep = sleep
        // `lastPathComponent` ignores a trailing slash, so ".../v1/" is handled too.
        root = baseURL.lastPathComponent == "v1" ? baseURL.deletingLastPathComponent() : baseURL
    }

    /// Makes sure `model` is loaded with enough context.
    ///
    /// - Parameters:
    ///   - model: The model key, exactly as LM Studio lists it.
    ///   - contextTokens: The context Matu wants, in tokens.
    /// - Returns: The context the loaded model has: `contextTokens`, the
    ///   model's maximum when that is smaller, or what LM Studio reports
    ///   after loading when that is smaller still.
    /// - Throws: `ChatModelError.modelNotFound` when LM Studio has no language
    ///   model with that key; `.loadFailed` when LM Studio refuses the load or
    ///   has no loading interface; `.serverUnreachable`, `.http` and
    ///   `.badResponse` as for the chat client.
    public func prepare(model: String, contextTokens: Int) async throws -> Int {
        // Count the use before queueing, so an unload queued meanwhile sees it
        // and stands down; give it back if the prepare fails.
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
    /// - Parameters:
    ///   - model: The model key passed to `prepare`.
    ///   - idle: How long the model stays loaded after the last use ends;
    ///     `.zero` unloads before returning.
    public func release(model: String, after idle: Duration) async {
        guard let open = uses[model], open > 0 else { return }
        uses[model] = open - 1
        guard open == 1, owned[model] != nil else { return }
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

    /// Waits for every unload still in its idle period. For tests.
    func settle() async {
        for task in pending.values { await task.value }
    }

    private func unloadWhenIdle(_ model: String) async {
        try? await serial(model) {
            // Re-checked inside the queue: a prepare may have arrived meanwhile.
            guard await self.uses[model, default: 0] == 0, let id = await self.owned[model] else { return }
            _ = try await self.post("unload", body: ["instance_id": .string(id)])
            await self.forget(model)
        }
    }

    private func forget(_ model: String) { owned[model] = nil }
    private func own(_ model: String, instance: String) { owned[model] = instance }

    /// Runs `step` after every step queued before it for `model`.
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
        let models = try await list(model: model, contextTokens: contextTokens)
        guard let entry = models.first(where: { $0.key == model && $0.type == "llm" }) else {
            throw ChatModelError.modelNotFound(requested: model,
                                               available: models.filter { $0.type == "llm" }.map(\.key))
        }
        let target = entry.maxContextLength.map { min($0, contextTokens) } ?? contextTokens
        let instances = entry.loadedInstances ?? []
        if instances.contains(where: { $0.config?.contextLength ?? 0 >= target }) {
            return target
        }
        for instance in instances {
            _ = try await post("unload", body: ["instance_id": .string(instance.id)])
            if owned[model] == instance.id { owned[model] = nil }
        }
        let data: Data
        do {
            data = try await post("load", body: ["model": .string(model), "context_length": .int(target),
                                                 "echo_load_config": .bool(true)])
        } catch let ChatModelError.http(_, body) {
            throw ChatModelError.loadFailed(model: model, contextTokens: target, reason: body)
        }
        let reply = try? JSONDecoder().decode(LoadReply.self, from: data)
        own(model, instance: reply?.instanceID ?? model)
        let loaded = reply?.loadConfig?.contextLength
        return loaded.map { min($0, target) } ?? target
    }

    // MARK: - Requests

    private func list(model: String, contextTokens: Int) async throws -> [ModelEntry] {
        var request = URLRequest(url: root.appending(path: "api/v1/models"), timeoutInterval: timeout)
        request.httpMethod = "GET"
        let data: Data
        do {
            data = try await send(request)
        } catch ChatModelError.http(404, _) {
            throw ChatModelError.loadFailed(
                model: model, contextTokens: contextTokens,
                reason: "This LM Studio has no model-loading interface (GET /api/v1/models answered 404). Update LM Studio.")
        }
        guard let decoded = try? JSONDecoder().decode(ModelList.self, from: data) else {
            throw ChatModelError.badResponse("api/v1/models: " + String(String(decoding: data, as: UTF8.self).prefix(200)))
        }
        return decoded.models
    }

    private enum Value: Encodable {
        case string(String), int(Int), bool(Bool)
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .string(let s): try c.encode(s)
            case .int(let i): try c.encode(i)
            case .bool(let b): try c.encode(b)
            }
        }
    }

    private func post(_ action: String, body: [String: Value]) async throws -> Data {
        var request = URLRequest(url: root.appending(path: "api/v1/models/\(action)"), timeoutInterval: timeout)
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

    private struct ModelList: Decodable { let models: [ModelEntry] }

    private struct ModelEntry: Decodable {
        struct Instance: Decodable {
            struct Config: Decodable {
                let contextLength: Int?
                enum CodingKeys: String, CodingKey { case contextLength = "context_length" }
            }
            let id: String
            let config: Config?
        }
        let type: String?
        let key: String
        let maxContextLength: Int?
        let loadedInstances: [Instance]?
        enum CodingKeys: String, CodingKey {
            case type, key
            case maxContextLength = "max_context_length"
            case loadedInstances = "loaded_instances"
        }
    }

    private struct LoadReply: Decodable {
        struct Config: Decodable {
            let contextLength: Int?
            enum CodingKeys: String, CodingKey { case contextLength = "context_length" }
        }
        let loadConfig: Config?
        let instanceID: String?
        enum CodingKeys: String, CodingKey {
            case loadConfig = "load_config"
            case instanceID = "instance_id"
        }
    }
}
