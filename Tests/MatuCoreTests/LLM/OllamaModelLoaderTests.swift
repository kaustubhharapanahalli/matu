import Foundation
import Testing
@testable import MatuCore

/// Unit and guard tests for `OllamaModelLoader`.
/// All traffic goes to `StubServer`. The reply shapes copy what Ollama 0.40.19
/// returned on 2026-12-03 for `GET /api/ps`, `GET /api/tags` and
/// `POST /api/generate`.
@Suite("OllamaModelLoader")
struct OllamaModelLoaderTests {
    static let model = "gemma4:26b-a4b-32k"

    /// What Ollama has running, model name to context length.
    final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var models: [String: Int] = [:]
        func set(_ m: String, _ c: Int) { lock.withLock { models[m] = c } }
        func clear(_ m: String) { _ = lock.withLock { models.removeValue(forKey: m) } }
        var all: [String: Int] { lock.withLock { models } }
    }

    /// A server that has `installed` (name to the context it loads with), runs
    /// `running` at first, and loads or unloads through `/api/generate`.
    static func server(installed: [String: Int] = [model: 32_000], running: [String: Int] = [:],
                       loadStatus: Int = 200, unloadStatus: Int = 200,
                       listsLoaded: Bool = true) -> (StubServer, Running) {
        let state = Running()
        for (m, c) in running { state.set(m, c) }
        let s = StubServer(baseURLs: [URL(string: "http://ollama-\(UUID().uuidString.lowercased()).test:11434/v1")!]) { req in
            switch req.url.path {
            case "/api/ps":
                let items = state.all.sorted { $0.key < $1.key }.map {
                    #"{"name":"\#($0.key)","model":"\#($0.key)","size_vram":17300000000,"context_length":\#($0.value)}"#
                }
                return .json(status: 200, body: #"{"models":[\#(items.joined(separator: ","))]}"#)
            case "/api/tags":
                let items = installed.keys.sorted().map { #"{"name":"\#($0)","model":"\#($0)"}"# }
                return .json(status: 200, body: #"{"models":[\#(items.joined(separator: ","))]}"#)
            case "/api/generate":
                let body = (try? JSONSerialization.jsonObject(with: req.body ?? Data())) as? [String: Any]
                let name = body?["model"] as? String ?? ""
                if body?["keep_alive"] as? Int == 0 {
                    if unloadStatus != 200 { return .json(status: unloadStatus, body: #"{"error":"busy"}"#) }
                    state.clear(name)
                    return .json(status: 200, body: #"{"model":"\#(name)","response":"","done":true,"done_reason":"unload"}"#)
                }
                guard let context = installed[name] else {
                    return .json(status: 404, body: #"{"error":"model '\#(name)' not found"}"#)
                }
                if loadStatus != 200 { return .json(status: loadStatus, body: #"{"error":"out of memory"}"#) }
                if listsLoaded { state.set(name, context) }
                return .json(status: 200, body: #"{"model":"\#(name)","response":"","done":true,"done_reason":"load"}"#)
            default:
                return .json(status: 404, body: "404 page not found")
            }
        }
        return (s, state)
    }

    static func loader(_ s: StubServer, sleep: @escaping @Sendable (Duration) async -> Void = { _ in }) -> OllamaModelLoader {
        OllamaModelLoader(baseURL: s.baseURL, session: s.session, sleep: sleep)
    }

    static func generates(_ s: StubServer) -> [String] {
        s.received.filter { $0.method == "POST" && $0.url.path == "/api/generate" }
            .map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
    }

    static let load = #"{"model":"gemma4:26b-a4b-32k","prompt":""}"#
    static let unload = #"{"keep_alive":0,"model":"gemma4:26b-a4b-32k"}"#

    // MARK: prepare

    @Test("a model that is not running is loaded, and the context Ollama reports is returned")
    func loadsAndReportsContext() async throws {
        let (s, _) = Self.server()
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 32_000)
        #expect(Self.generates(s) == [Self.load])
    }

    @Test("a model running with less context than asked plans for what it has")
    func smallerContextWins() async throws {
        let (s, _) = Self.server(installed: [Self.model: 8192])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 8192)
    }

    @Test("a model running with more context than asked plans for the setting")
    func settingCapsContext() async throws {
        let (s, _) = Self.server(running: [Self.model: 65_536])
        let used = try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        #expect(used == 32_000)
        #expect(Self.generates(s).isEmpty)
    }

    @Test("a model asked for without a tag matches Ollama's name:latest")
    func latestTagMatches() async throws {
        let (s, _) = Self.server(running: ["gemma4-26b:latest": 16_384])
        let used = try await Self.loader(s).prepare(model: "gemma4-26b", contextTokens: 32_000)
        #expect(used == 16_384)
        #expect(Self.generates(s).isEmpty)
    }

    @Test("the native interface is found from a base URL with or without a trailing slash")
    func trailingSlash() async throws {
        let (s, _) = Self.server()
        let slashed = URL(string: s.baseURL.absoluteString + "/")!
        _ = try await OllamaModelLoader(baseURL: slashed, session: s.session).prepare(model: Self.model, contextTokens: 1000)
        #expect(s.received.map(\.url.path).allSatisfy { $0.hasPrefix("/api/") })
    }

    @Test("determinism: the same state gives the same requests, byte for byte")
    func determinism() async throws {
        let (a, _) = Self.server(), (b, _) = Self.server()
        let la = Self.loader(a), lb = Self.loader(b)
        #expect(try await la.prepare(model: Self.model, contextTokens: 32_000)
            == (try await lb.prepare(model: Self.model, contextTokens: 32_000)))
        await la.release(model: Self.model, after: .zero)
        await lb.release(model: Self.model, after: .zero)
        #expect(a.received.map { "\($0.method) \($0.url.path)" } == b.received.map { "\($0.method) \($0.url.path)" })
        #expect(Self.generates(a) == Self.generates(b))
    }

    @Test("guard: a model Ollama does not have throws modelNotFound listing what it has")
    func guardMissingModel() async throws {
        let (s, _) = Self.server(installed: ["gemma4:12b": 32_768])
        await #expect(throws: ChatModelError.modelNotFound(requested: Self.model, available: ["gemma4:12b"])) {
            try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        }
    }

    @Test("guard: a refused load throws loadFailed with Ollama's reason")
    func guardRefusedLoad() async throws {
        let (s, _) = Self.server(loadStatus: 500)
        await #expect(throws: ChatModelError.loadFailed(model: Self.model, contextTokens: 32_000,
                                                        reason: #"{"error":"out of memory"}"#)) {
            try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        }
    }

    @Test("guard: a load Ollama does not then list as running throws loadFailed, never a guessed context")
    func guardUnlistedLoad() async throws {
        let (s, _) = Self.server(listsLoaded: false)
        await #expect(throws: ChatModelError.self) {
            try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        }
    }

    @Test("guard: nothing answering throws serverUnreachable with the configured address")
    func guardUnreachable() async throws {
        let s = StubServer { _ in .failure(.cannotConnectToHost) }
        await #expect(throws: ChatModelError.serverUnreachable(s.baseURL)) {
            try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        }
    }

    @Test("guard: a running list that is not the documented shape throws badResponse")
    func guardBadList() async throws {
        let s = StubServer { _ in .json(status: 200, body: #"{"unexpected":true}"#) }
        await #expect(throws: ChatModelError.self) {
            try await Self.loader(s).prepare(model: Self.model, contextTokens: 32_000)
        }
    }

    // MARK: release

    @Test("release unloads a model Matu loaded")
    func releaseUnloads() async throws {
        let (s, state) = Self.server()
        let l = Self.loader(s)
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .zero)
        #expect(Self.generates(s) == [Self.load, Self.unload])
        #expect(state.all.isEmpty)
    }

    @Test("release leaves alone a model that was already running before Matu used it")
    func releaseLeavesForeign() async throws {
        let (s, state) = Self.server(running: [Self.model: 32_000])
        let l = Self.loader(s)
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .zero)
        #expect(Self.generates(s).isEmpty)
        #expect(state.all == [Self.model: 32_000])
    }

    @Test("with two uses open, the model is unloaded only when the last one is released")
    func lastUseUnloads() async throws {
        let (s, _) = Self.server()
        let l = Self.loader(s)
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .zero)
        #expect(Self.generates(s) == [Self.load])
        await l.release(model: Self.model, after: .zero)
        #expect(Self.generates(s) == [Self.load, Self.unload])
    }

    @Test("after an idle period the model is unloaded; a use during it cancels the unload")
    func idlePeriod() async throws {
        let gate = LMStudioModelLoaderTests.Gate()
        let (s, _) = Self.server()
        let l = Self.loader(s) { _ in await gate.wait() }
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .seconds(300))
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await gate.release()
        await l.settle()
        #expect(Self.generates(s) == [Self.load])
        await l.release(model: Self.model, after: .zero)
        #expect(Self.generates(s) == [Self.load, Self.unload])
    }

    @Test("guard: a refused unload does not throw, and the next release tries again")
    func guardRefusedUnload() async throws {
        let (s, _) = Self.server(unloadStatus: 500)
        let l = Self.loader(s)
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .zero)
        _ = try await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .zero)
        // Still running after the refused unload, and still Matu's to unload.
        #expect(Self.generates(s) == [Self.load, Self.unload, Self.unload])
    }

    @Test("guard: a release without a matching prepare unloads nothing")
    func guardUnmatchedRelease() async throws {
        let (s, _) = Self.server(running: [Self.model: 32_000])
        await Self.loader(s).release(model: Self.model, after: .zero)
        #expect(s.received.isEmpty)
    }

    @Test("guard: a failed prepare holds no use, so a later release unloads nothing")
    func guardFailedPrepare() async throws {
        let (s, _) = Self.server(loadStatus: 500)
        let l = Self.loader(s)
        _ = try? await l.prepare(model: Self.model, contextTokens: 32_000)
        await l.release(model: Self.model, after: .zero)
        #expect(Self.generates(s) == [Self.load])
    }
}
