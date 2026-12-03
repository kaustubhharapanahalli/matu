import Foundation
import Testing
@testable import MatuCore

/// Tests for `ModelServerProbe`, used by Settings "Test connection"
///. Serialized because the two `detect`
/// tests stub the same localhost preset addresses.
@Suite("ModelServerProbe", .serialized)
struct ModelServerProbeTests {
    @Test("A server that answers is reachable with its models")
    func reachable() async {
        let server = StubServer(models: ["google/gemma-4-e4b", "text-embedding-nomic-embed-text-v1.5"])
        let result = await ModelServerProbe.probe(server.baseURL, session: server.session)
        #expect(result == .reachable(models: ["google/gemma-4-e4b", "text-embedding-nomic-embed-text-v1.5"]))
        #expect(result.isReachable)
        #expect(result.models == ["google/gemma-4-e4b", "text-embedding-nomic-embed-text-v1.5"])
    }

    @Test("A server that does not answer is reported unreachable, not thrown")
    func unreachable() async {
        let server = StubServer { _ in .failure(.cannotConnectToHost) }
        let result = await ModelServerProbe.probe(server.baseURL, session: server.session)
        let matches = result == .failed(.serverUnreachable(server.baseURL))
        #expect(matches, "got \(String(describing: result))")
        #expect(!result.isReachable)
        #expect(result.models == [])
    }

    @Test("A server that answers with an error status is reported with that error")
    func httpError() async {
        let server = StubServer { _ in .json(status: 503, body: "busy") }
        let result = await ModelServerProbe.probe(server.baseURL, session: server.session)
        #expect(result == .failed(.http(status: 503, body: "busy")))
    }

    @Test("detect returns only presets that answer, in the order given, and skips Custom")
    func detect() async {
        let lm = ModelServerPreset.lmStudio.defaultBaseURL!
        let ollama = ModelServerPreset.ollama.defaultBaseURL!
        let mlx = ModelServerPreset.mlx.defaultBaseURL!
        let server = StubServer(baseURLs: [lm, ollama, mlx]) { req in
            switch req.url.port {
            case 1234: return .json(status: 200, body: StubServer.modelsJSON(["a"]))
            case 8080: return .json(status: 200, body: StubServer.modelsJSON(["b", "c"]))
            default: return .failure(.cannotConnectToHost)
            }
        }
        let found = await ModelServerProbe.detect(presets: [.mlx, .custom, .ollama, .lmStudio],
                                                  session: server.session)
        let matches = found == [
            DetectedServer(preset: .mlx, baseURL: mlx, models: ["b", "c"]),
            DetectedServer(preset: .lmStudio, baseURL: lm, models: ["a"]),
        ]
        #expect(matches, "got \(found.map { "\($0.preset) \($0.baseURL.absoluteString) \($0.models)" })")
        #expect(server.received.count == 3) // Custom has no address, so no request.
    }

    @Test("detect with nothing running returns an empty list")
    func detectNone() async {
        let urls = [ModelServerPreset.lmStudio, .ollama, .mlx].map { $0.defaultBaseURL! }
        let server = StubServer(baseURLs: urls) { _ in .failure(.cannotConnectToHost) }
        let found = await ModelServerProbe.detect(session: server.session)
        #expect(found.isEmpty, "got \(found.map(\.baseURL.absoluteString))")
    }
}
