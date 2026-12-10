import Foundation
import Testing
@testable import MatuCore

/// Unit, guard and determinism tests for downloading Ollama models.
/// Reply shapes copy what Ollama 0.40.21 sent for `POST /api/pull` on
/// 2026-12-09: progress lines with a per-layer `total` and `completed`, an
/// error as an `{"error": …}` line inside a 200 reply, and a malformed name
/// answered with HTTP 400.
@Suite("Ollama model download")
struct OllamaModelDownloadTests {
    static let layerA = "sha256:797b70c4edf85907fe0a49eb85811256f65fa0f7bf52166b147fd16be2be4662"
    static let layerB = "sha256:c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4"

    /// A successful pull of two layers, 1000 and 100 bytes.
    static let success = [
        #"{"status":"pulling manifest"}"#,
        #"{"status":"pulling 797b70c4edf8","digest":"\#(layerA)","total":1000}"#,
        #"{"status":"pulling 797b70c4edf8","digest":"\#(layerA)","total":1000,"completed":400}"#,
        #"{"status":"pulling 797b70c4edf8","digest":"\#(layerA)","total":1000,"completed":1000}"#,
        #"{"status":"pulling c71d239df917","digest":"\#(layerB)","total":100,"completed":100}"#,
        #"{"status":"verifying sha256 digest"}"#,
        #"{"status":"writing manifest"}"#,
        #"{"status":"success"}"#,
    ].joined(separator: "\n") + "\n"

    static func server(status: Int = 200, body: String) -> StubServer {
        StubServer(baseURLs: [URL(string: "http://ollama-\(UUID().uuidString.lowercased()).test:11434/v1")!]) { req in
            req.url.path == "/api/pull" ? .json(status: status, body: body) : .json(status: 404, body: "404 page not found")
        }
    }

    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [ModelDownloadProgress] = []
        func add(_ p: ModelDownloadProgress) { lock.withLock { items.append(p) } }
        var all: [ModelDownloadProgress] { lock.withLock { items } }
    }

    // MARK: Progress

    @Test("progress sums every layer seen so far; a later line for a layer replaces its count")
    func progressSums() throws {
        var p = ModelDownloadProgress()
        #expect(p.fraction == nil)
        try p.apply(line: #"{"status":"pulling manifest"}"#)
        #expect(p.status == "pulling manifest" && p.fraction == nil)
        try p.apply(line: #"{"status":"pulling a","digest":"a","total":1000,"completed":400}"#)
        #expect(p.completed == 400 && p.total == 1000 && p.fraction == 0.4)
        try p.apply(line: #"{"status":"pulling a","digest":"a","total":1000,"completed":1000}"#)
        try p.apply(line: #"{"status":"pulling b","digest":"b","total":1000}"#)
        #expect(p.completed == 1000 && p.total == 2000 && p.fraction == 0.5)
        try p.apply(line: #"{"status":"success"}"#)
        #expect(p.isFinished)
    }

    @Test("guard: an error line is thrown with Ollama's reason, not shown as progress")
    func progressErrorLine() {
        var p = ModelDownloadProgress()
        #expect(throws: ModelDownloadError.refused(model: "", reason: "pull model manifest: file does not exist")) {
            try p.apply(line: #"{"error":"pull model manifest: file does not exist"}"#)
        }
    }

    @Test("guard: a line that is not JSON is an error, not silently skipped")
    func progressGarbage() {
        var p = ModelDownloadProgress()
        #expect(throws: ModelDownloadError.self) { try p.apply(line: "<html>") }
    }

    @Test("blank lines between progress lines are ignored")
    func progressBlank() throws {
        var p = ModelDownloadProgress()
        try p.apply(line: "   ")
        #expect(p == ModelDownloadProgress())
    }

    // MARK: Names

    @Test("library names, tags, namespaces and Hugging Face names are accepted",
          arguments: ["gemma4:12b", "gemma4", "gemma4:26b-a4b-it-q8_0", "library/qwen3:8b",
                      "hf.co/bartowski/Llama-3.2-1B-Instruct-GGUF:Q4_K_M"])
    func validNames(name: String) {
        #expect(OllamaLibrary.nameProblem(name) == nil)
    }

    @Test("guard: blank, spaced, punctuated or over-long names are refused before anything is sent",
          arguments: ["", "  ", "Bad Name!", "gemma4:", ":12b", "gemma4::12b", "a/../b", String(repeating: "a", count: 201)])
    func invalidNames(name: String) {
        #expect(OllamaLibrary.nameProblem(name) != nil)
    }

    // MARK: Recommended models

    @Test("the recommended models are Gemma 4 26B (first) and 12B, each with a size")
    func recommended() {
        #expect(OllamaLibrary.recommended.map(\.name) == ["gemma4:26b-a4b", "gemma4:12b"])
        #expect(OllamaLibrary.recommended.allSatisfy { !$0.size.isEmpty && !$0.note.isEmpty })
        #expect(OllamaLibrary.recommended.allSatisfy { OllamaLibrary.nameProblem($0.name) == nil })
    }

    @Test("a recommended model counts as installed under its own name, as name:latest, or as a variant made from it")
    func installedAs() {
        let installed = ["gemma4:26b-a4b-32k", "gemma4:12b", "llama3:latest"]
        #expect(OllamaLibrary.installedName(of: "gemma4:26b-a4b", in: installed) == "gemma4:26b-a4b-32k")
        #expect(OllamaLibrary.installedName(of: "gemma4:12b", in: installed) == "gemma4:12b")
        #expect(OllamaLibrary.installedName(of: "llama3", in: installed) == "llama3:latest")
        #expect(OllamaLibrary.installedName(of: "gemma4:e4b", in: installed) == nil)
        // A longer tag that is not a dash-variant does not count.
        #expect(OllamaLibrary.installedName(of: "gemma4:12", in: installed) == nil)
    }

    @Test("an exact name wins over a variant")
    func installedExactFirst() {
        #expect(OllamaLibrary.installedName(of: "gemma4:12b", in: ["gemma4:12b-32k", "gemma4:12b"]) == "gemma4:12b")
    }

    // MARK: Downloader

    @Test("a pull streams progress and ends finished; the request names the model and asks for a stream")
    func pull() async throws {
        let s = Self.server(body: Self.success)
        let seen = Seen()
        let last = try await OllamaModelDownloader(baseURL: s.baseURL, session: s.session)
            .download("gemma4:12b") { seen.add($0) }
        #expect(last.isFinished && last.fraction == 1)
        #expect(seen.all.map(\.status).first == "pulling manifest")
        #expect(seen.all.compactMap(\.fraction).contains(0.4))
        let req = try #require(s.received.first)
        #expect(req.method == "POST" && req.url.path == "/api/pull")
        let body = try JSONSerialization.jsonObject(with: req.body ?? Data()) as? [String: Any]
        #expect(body?["model"] as? String == "gemma4:12b")
        #expect(body?["stream"] as? Bool == true)
    }

    @Test("guard: an error line inside a 200 reply fails the download with Ollama's reason")
    func pullErrorLine() async {
        let s = Self.server(body: #"{"status":"pulling manifest"}"# + "\n" + #"{"error":"pull model manifest: file does not exist"}"# + "\n")
        await #expect(throws: ModelDownloadError.refused(model: "gemma4:nosuchtag",
                                                         reason: "pull model manifest: file does not exist")) {
            try await OllamaModelDownloader(baseURL: s.baseURL, session: s.session).download("gemma4:nosuchtag") { _ in }
        }
    }

    @Test("guard: an HTTP error status fails with the body's reason")
    func pullHTTPError() async {
        let s = Self.server(status: 400, body: #"{"error":"invalid model name"}"#)
        await #expect(throws: ModelDownloadError.refused(model: "gemma4:x", reason: "invalid model name")) {
            try await OllamaModelDownloader(baseURL: s.baseURL, session: s.session).download("gemma4:x") { _ in }
        }
    }

    @Test("guard: a reply that stops before success is not reported as a finished download")
    func pullCutOff() async {
        let cut = Self.success.components(separatedBy: "\n").prefix(4).joined(separator: "\n")
        let s = Self.server(body: cut)
        await #expect(throws: ModelDownloadError.unfinished(model: "gemma4:12b")) {
            try await OllamaModelDownloader(baseURL: s.baseURL, session: s.session).download("gemma4:12b") { _ in }
        }
    }

    @Test("guard: an invalid name is refused without contacting Ollama")
    func pullInvalidName() async {
        let s = Self.server(body: Self.success)
        await #expect(throws: ModelDownloadError.self) {
            try await OllamaModelDownloader(baseURL: s.baseURL, session: s.session).download("Bad Name!") { _ in }
        }
        #expect(s.received.isEmpty)
    }

    @Test("guard: Ollama not running is reported as unreachable")
    func pullUnreachable() async {
        let s = StubServer(baseURLs: [URL(string: "http://ollama-\(UUID().uuidString.lowercased()).test:11434/v1")!]) { _ in
            .failure(.cannotConnectToHost)
        }
        await #expect(throws: ChatModelError.serverUnreachable(s.baseURL)) {
            try await OllamaModelDownloader(baseURL: s.baseURL, session: s.session).download("gemma4:12b") { _ in }
        }
    }

    @Test("determinism: the same lines give the same progress")
    func deterministic() throws {
        func run() throws -> ModelDownloadProgress {
            var p = ModelDownloadProgress()
            for line in Self.success.components(separatedBy: "\n") { try p.apply(line: line) }
            return p
        }
        #expect(try run() == run())
    }
}
