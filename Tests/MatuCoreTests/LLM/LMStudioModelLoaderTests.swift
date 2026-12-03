import Foundation
import Testing
@testable import MatuCore

/// Unit and guard tests for `LMStudioModelLoader`.
/// All traffic goes to `StubServer`; the list replies copy the shape LM Studio
/// returned on 2026-12-01 for `GET /api/v1/models`.
@Suite("LMStudioModelLoader")
struct LMStudioModelLoaderTests {
    static let model = "google/gemma-4-26b-a4b"

    /// One `models` entry. `loaded` gives the context length of each loaded instance.
    static func entry(_ key: String = model, max: Int = 262_144, loaded: [(id: String, context: Int)] = []) -> String {
        let instances = loaded.map {
            #"{"id":"\#($0.id)","config":{"context_length":\#($0.context),"eval_batch_size":512,"parallel":4}}"#
        }
        return #"{"type":"llm","key":"\#(key)","max_context_length":\#(max),"loaded_instances":[\#(instances.joined(separator: ","))]}"#
    }

    static func list(_ entries: [String]) -> String { #"{"models":[\#(entries.joined(separator: ","))]}"# }

    /// What a successful load did, so the next list reports it as LM Studio would.
    final class Loaded: @unchecked Sendable {
        private let lock = NSLock()
        private var context: Int?
        func set(_ c: Int) { lock.withLock { context = c } }
        func clear() { lock.withLock { context = nil } }
        var value: Int? { lock.withLock { context } }
    }

    /// A server whose list is `entries`, plus `model` loaded at the size of
    /// the last successful load; load echoes `echo` (or the requested size),
    /// unload answers `unloadStatus` and, on 200, makes the model unloaded.
    static func server(_ entries: [String], echo: Int? = nil, loadStatus: Int = 200,
                       loadBody: String? = nil, unloadStatus: Int = 200) -> StubServer {
        let loaded = Loaded()
        return StubServer(baseURLs: [URL(string: "http://lms-\(UUID().uuidString.lowercased()).test:1234/v1")!]) { req in
            switch req.url.path {
            case "/api/v1/models":
                guard let c = loaded.value else { return .json(status: 200, body: list(entries)) }
                return .json(status: 200, body: list([entry(loaded: [(model, c)])]))
            case "/api/v1/models/load":
                let body = (try? JSONSerialization.jsonObject(with: req.body ?? Data())) as? [String: Any]
                let asked = body?["context_length"] as? Int ?? 0
                if loadStatus != 200 { return .json(status: loadStatus, body: loadBody ?? "{}") }
                loaded.set(echo ?? asked)
                return .json(status: 200, body: #"{"type":"llm","instance_id":"\#(model)","status":"loaded","load_config":{"context_length":\#(echo ?? asked)}}"#)
            case "/api/v1/models/unload":
                if unloadStatus != 200 { return .json(status: unloadStatus, body: #"{"error":"busy"}"#) }
                loaded.clear()
                return .json(status: 200, body: #"{"instance_id":"x"}"#)
            default:
                return .json(status: 404, body: #"{"error":"no route"}"#)
            }
        }
    }

    static func loader(_ s: StubServer, sleep: @escaping @Sendable (Duration) async -> Void = { _ in }) -> LMStudioModelLoader {
        LMStudioModelLoader(baseURL: s.baseURL, session: s.session, sleep: sleep)
    }

    /// A sleep that lasts until the test opens it, so the idle period is
    /// controlled by the test rather than by the wall clock.
    actor Gate {
        private var open = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if open { return }
            await withCheckedContinuation { waiting.append($0) }
        }
        func release() {
            open = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    static func posts(_ s: StubServer, _ suffix: String) -> [StubServer.Received] {
        s.received.filter { $0.method == "POST" && $0.url.path == "/api/v1/models/\(suffix)" }
    }

    static func json(_ r: StubServer.Received) -> String { String(decoding: r.body ?? Data(), as: UTF8.self) }

    // MARK: behaviour

    @Test("a model already loaded with enough context is used as it is: no load, no unload")
    func alreadyLoaded() async throws {
        let s = Self.server([Self.entry(loaded: [(Self.model, 32_768)])])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 16_000)
        #expect(used == 16_000)
        #expect(Self.posts(s, "load").isEmpty)
        #expect(Self.posts(s, "unload").isEmpty)
    }

    @Test("a model that is not loaded is loaded at the requested context, with the exact body")
    func loadsWhenAbsent() async throws {
        let s = Self.server([Self.entry()])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 32_000)
        let loads = Self.posts(s, "load")
        #expect(loads.count == 1)
        #expect(Self.json(loads[0]) == #"{"context_length":32000,"echo_load_config":true,"model":"google/gemma-4-26b-a4b"}"#)
        #expect(loads[0].headers["Content-Type"] == "application/json")
    }

    @Test("an instance loaded with too little context is unloaded, then the model is loaded again")
    func reloadsWhenTooSmall() async throws {
        let s = Self.server([Self.entry(loaded: [(Self.model, 4096)])])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 8000)
        #expect(used == 8000)
        let paths = s.received.filter { $0.method == "POST" }.map(\.url.lastPathComponent)
        #expect(paths == ["unload", "load"])
        #expect(Self.json(Self.posts(s, "unload")[0]) == #"{"instance_id":"google/gemma-4-26b-a4b"}"#)
    }

    @Test("one big-enough instance is used even if a small one is loaded too")
    func bigInstanceWins() async throws {
        let s = Self.server([Self.entry(loaded: [(Self.model, 4096), ("\(Self.model):2", 65_536)])])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 32_000)
        #expect(s.received.filter { $0.method == "POST" }.isEmpty)
    }

    @Test("a context larger than the model allows is capped at the model's maximum")
    func capsAtModelMaximum() async throws {
        let s = Self.server([Self.entry(max: 8192)])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 8192)
        #expect(Self.json(Self.posts(s, "load")[0]).contains(#""context_length":8192"#))
    }

    @Test("when LM Studio loads less than asked, the size it reports is the one returned")
    func echoedSizeWins() async throws {
        let s = Self.server([Self.entry()], echo: 16_384)
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 16_384)
    }

    @Test("concurrent prepares for the same model send one load")
    func concurrentPreparesShareOneLoad() async throws {
        let s = Self.server([Self.entry()])
        let loader = Self.loader(s)
        async let a = loader.prepare(model: Self.model, contextTokens: 8000)
        async let b = loader.prepare(model: Self.model, contextTokens: 8000)
        let (x, y) = try await (a, b)
        #expect(x == 8000 && y == 8000)
        #expect(Self.posts(s, "load").count == 1)
    }

    @Test("the native interface is found from a base URL with or without a trailing slash")
    func rootFromBaseURL() async throws {
        let s = Self.server([Self.entry(loaded: [(Self.model, 8192)])])
        let slashed = URL(string: s.baseURL.absoluteString + "/")!
        _ = try await LMStudioModelLoader(baseURL: slashed, session: s.session).prepare(model: Self.model, contextTokens: 8000)
        #expect(s.received.first?.url.path == "/api/v1/models")
    }

    @Test("determinism: the same state gives the same requests, byte for byte")
    func deterministic() async throws {
        var runs: [[String]] = []
        for _ in 0..<2 {
            let s = Self.server([Self.entry(loaded: [(Self.model, 4096)])])
            _ = try await Self.loader(s).prepare(model: Self.model, contextTokens: 12_000)
            runs.append(s.received.map { "\($0.method) \($0.url.path) \(Self.json($0))" })
        }
        #expect(runs[0] == runs[1])
    }

    // MARK: guards

    @Test("guard: a model LM Studio does not have throws modelNotFound listing its language models")
    func unknownModel() async throws {
        let s = Self.server([Self.entry("qwen/qwen3-8b"),
                             #"{"type":"embedding","key":"nomic-embed","max_context_length":2048,"loaded_instances":[]}"#])
        await #expect(throws: ChatModelError.modelNotFound(requested: Self.model, available: ["qwen/qwen3-8b"])) {
            _ = try await Self.loader(s).prepare(model: Self.model, contextTokens: 8000)
        }
        #expect(Self.posts(s, "load").isEmpty)
    }

    @Test("guard: a refused load throws loadFailed with the server's reason, and nothing is retried")
    func loadRefused() async throws {
        let body = #"{"error":"insufficient system resources"}"#
        let s = Self.server([Self.entry()], loadStatus: 500, loadBody: body)
        await #expect(throws: ChatModelError.loadFailed(model: Self.model, contextTokens: 64_000, reason: body)) {
            _ = try await Self.loader(s).prepare(model: Self.model, contextTokens: 64_000)
        }
        #expect(Self.posts(s, "load").count == 1)
    }

    @Test("guard: an LM Studio without the loading interface throws loadFailed, never a silent default")
    func noNativeInterface() async throws {
        let s = StubServer(baseURLs: [URL(string: "http://old-\(UUID().uuidString.lowercased()).test:1234/v1")!]) { _ in
            .json(status: 404, body: #"{"error":"Unexpected endpoint or method."}"#)
        }
        do {
            _ = try await Self.loader(s).prepare(model: Self.model, contextTokens: 8000)
            Issue.record("expected loadFailed")
        } catch let ChatModelError.loadFailed(model, context, reason) {
            #expect(model == Self.model && context == 8000)
            #expect(reason.contains("Update LM Studio"))
        }
    }

    @Test("guard: nothing answering throws serverUnreachable with the configured address")
    func unreachable() async throws {
        let s = StubServer(baseURLs: [URL(string: "http://down-\(UUID().uuidString.lowercased()).test:1234/v1")!]) { _ in
            .failure(.cannotConnectToHost)
        }
        await #expect(throws: ChatModelError.serverUnreachable(s.baseURL)) {
            _ = try await Self.loader(s).prepare(model: Self.model, contextTokens: 8000)
        }
    }

    @Test("guard: a list reply that is not the documented shape throws badResponse")
    func malformedList() async throws {
        let s = StubServer(baseURLs: [URL(string: "http://bad-\(UUID().uuidString.lowercased()).test:1234/v1")!]) { _ in
            .json(status: 200, body: #"{"data":[]}"#)
        }
        await #expect(throws: ChatModelError.self) {
            _ = try await Self.loader(s).prepare(model: Self.model, contextTokens: 8000)
        }
    }

    // MARK: release (unloading after use)

    @Test("release unloads the instance Matu loaded, by the instance id LM Studio returned")
    func releaseUnloadsWhatItLoaded() async throws {
        let s = Self.server([Self.entry()])
        let loader = Self.loader(s)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .zero)
        let unloads = Self.posts(s, "unload")
        #expect(unloads.count == 1)
        #expect(Self.json(unloads[0]) == #"{"instance_id":"google/gemma-4-26b-a4b"}"#)
    }

    @Test("release leaves alone a model that was already loaded before Matu used it")
    func releaseKeepsForeignInstance() async throws {
        let s = Self.server([Self.entry(loaded: [(Self.model, 32_768)])])
        let loader = Self.loader(s)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .zero)
        #expect(s.received.filter { $0.method == "POST" }.isEmpty)
    }

    @Test("with two uses open, the model is unloaded only when the last one is released")
    func releaseWaitsForLastUser() async throws {
        let s = Self.server([Self.entry()])
        let loader = Self.loader(s)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .zero)
        #expect(Self.posts(s, "unload").isEmpty)
        await loader.release(model: Self.model, after: .zero)
        #expect(Self.posts(s, "unload").count == 1)
    }

    @Test("after an idle period the model is unloaded")
    func releaseAfterIdle() async throws {
        let s = Self.server([Self.entry()])
        let gate = Gate()
        let loader = Self.loader(s, sleep: { _ in await gate.wait() })
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .seconds(300))
        #expect(Self.posts(s, "unload").isEmpty)
        await gate.release()
        await loader.settle()
        #expect(Self.posts(s, "unload").count == 1)
    }

    @Test("a new use during the idle period cancels the unload and reuses the loaded model")
    func prepareCancelsPendingUnload() async throws {
        let s = Self.server([Self.entry()])
        let gate = Gate()
        let loader = Self.loader(s, sleep: { _ in await gate.wait() })
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .seconds(300))
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await gate.release()
        await loader.settle()
        #expect(Self.posts(s, "unload").isEmpty)
        #expect(Self.posts(s, "load").count == 1)
        // The second use still owns the model: releasing it unloads.
        await loader.release(model: Self.model, after: .zero)
        #expect(Self.posts(s, "unload").count == 1)
    }

    @Test("a model unloaded by Matu is loaded again on the next use")
    func reloadAfterRelease() async throws {
        let s = Self.server([Self.entry()])
        let loader = Self.loader(s)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .zero)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        let paths = s.received.filter { $0.method == "POST" }.map(\.url.lastPathComponent)
        #expect(paths == ["load", "unload", "load"])
    }

    @Test("determinism: prepare then release sends the same requests, byte for byte")
    func releaseDeterministic() async throws {
        var runs: [[String]] = []
        for _ in 0..<2 {
            let s = Self.server([Self.entry()])
            let loader = Self.loader(s)
            _ = try await loader.prepare(model: Self.model, contextTokens: 12_000)
            await loader.release(model: Self.model, after: .zero)
            runs.append(s.received.map { "\($0.method) \($0.url.path) \(Self.json($0))" })
        }
        #expect(runs[0] == runs[1])
    }

    @Test("guard: a refused unload does not throw, and the next release tries again")
    func refusedUnloadRetried() async throws {
        let s = Self.server([Self.entry()], unloadStatus: 500)
        let loader = Self.loader(s)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .zero)
        #expect(Self.posts(s, "unload").count == 1)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await loader.release(model: Self.model, after: .zero)
        #expect(Self.posts(s, "unload").count == 2)
    }

    @Test("guard: a release without a matching prepare unloads nothing")
    func unmatchedRelease() async throws {
        let s = Self.server([Self.entry()])
        let loader = Self.loader(s)
        await loader.release(model: Self.model, after: .zero)
        #expect(s.received.isEmpty)
    }

    @Test("guard: a failed prepare holds no use, so a later release still unloads")
    func failedPrepareHoldsNoUse() async throws {
        let s = Self.server([Self.entry()])
        let loader = Self.loader(s)
        _ = try await loader.prepare(model: Self.model, contextTokens: 8000)
        await #expect(throws: ChatModelError.self) {
            _ = try await loader.prepare(model: "missing/model", contextTokens: 8000)
        }
        await loader.release(model: Self.model, after: .zero)
        #expect(Self.posts(s, "unload").count == 1)
    }
}
