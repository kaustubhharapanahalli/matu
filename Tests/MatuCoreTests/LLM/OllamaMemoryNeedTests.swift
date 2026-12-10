import Foundation
import Testing
@testable import MatuCore

/// How much memory loading a model will take, as `OllamaModelLoader` reads it
/// from Ollama. Reply shapes follow Ollama 0.40.21 on 2026-12-09: `/api/tags`
/// and `/api/ps` both carry `size` in bytes; the loaded size is larger than
/// the file because it includes the context.
@Suite("OllamaModelLoader: memory need")
struct OllamaMemoryNeedTests {
    static let model = "gemma4:26b-a4b-32k"
    static let fileSize: UInt64 = 16_800_000_000
    static let loadedSize: UInt64 = 17_370_000_000

    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var _running = false
        var running: Bool {
            get { lock.withLock { _running } }
            set { lock.withLock { _running = newValue } }
        }
    }

    static func server(running: Bool = false) -> (StubServer, State) {
        let state = State()
        state.running = running
        let s = StubServer(baseURLs: [URL(string: "http://ollama-\(UUID().uuidString.lowercased()).test:11434/v1")!]) { req in
            switch req.url.path {
            case "/api/ps":
                let item = #"{"name":"\#(model)","model":"\#(model)","size":\#(loadedSize),"context_length":32000}"#
                return .json(status: 200, body: state.running ? #"{"models":[\#(item)]}"# : #"{"models":[]}"#)
            case "/api/tags":
                return .json(status: 200, body: #"{"models":[{"name":"\#(model)","model":"\#(model)","size":\#(fileSize)}]}"#)
            case "/api/generate":
                let body = (try? JSONSerialization.jsonObject(with: req.body ?? Data())) as? [String: Any]
                state.running = body?["keep_alive"] as? Int != 0
                return .json(status: 200, body: #"{"done":true}"#)
            default:
                return .json(status: 404, body: "404 page not found")
            }
        }
        return (s, state)
    }

    @Test("A model that is already running needs no more memory")
    func runningNeedsNothing() async {
        let (s, _) = Self.server(running: true)
        let loader = OllamaModelLoader(baseURL: s.baseURL, session: s.session)
        #expect(await loader.memoryNeeded(model: Self.model) == 0)
    }

    @Test("A model never loaded by Matu needs at least its file size")
    func fileSizeFirst() async {
        let (s, _) = Self.server()
        let loader = OllamaModelLoader(baseURL: s.baseURL, session: s.session)
        #expect(await loader.memoryNeeded(model: Self.model) == Self.fileSize)
    }

    @Test("After Matu has loaded and unloaded it, the model needs the size it had when loaded")
    func remembersLoadedSize() async throws {
        let (s, _) = Self.server()
        let loader = OllamaModelLoader(baseURL: s.baseURL, session: s.session)
        _ = try await loader.prepare(model: Self.model, contextTokens: 32_000)
        await loader.release(model: Self.model, after: .zero)
        #expect(await loader.memoryNeeded(model: Self.model) == Self.loadedSize)
    }

    @Test("Guard: a model Ollama does not have, or a server that is down, gives unknown rather than zero")
    func unknown() async {
        let (s, _) = Self.server()
        let loader = OllamaModelLoader(baseURL: s.baseURL, session: s.session)
        #expect(await loader.memoryNeeded(model: "nope:1b") == nil)
        let down = OllamaModelLoader(baseURL: URL(string: "http://127.0.0.1:9/v1")!, timeout: 2)
        #expect(await down.memoryNeeded(model: Self.model) == nil)
    }
}
