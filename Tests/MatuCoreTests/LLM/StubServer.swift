import Foundation

/// A scripted HTTP server for tests, built on `URLProtocol`.
///
/// Each `StubServer` owns a unique host name and an ephemeral `URLSession`
/// whose only protocol class is `StubURLProtocol`. Requests are routed to the
/// server by host, so tests running in parallel never see each other's
/// traffic, and nothing ever reaches the network.
final class StubServer: @unchecked Sendable {
    /// One request as the server received it.
    struct Received: Sendable {
        var method: String
        var url: URL
        var body: Data?
        var headers: [String: String]
        var timeout: TimeInterval
    }

    /// What the server does with a request.
    enum Reply: Sendable {
        case json(status: Int, body: String)
        case failure(URLError.Code)
    }

    typealias Handler = @Sendable (Received) -> Reply

    let host: String
    /// Routing keys (`host:port`) this server answers for.
    let keys: [String]
    let baseURL: URL
    let session: URLSession
    private let lock = NSLock()
    private var _received: [Received] = []
    private let handler: Handler

    /// - Parameters:
    ///   - baseURLs: Addresses this server answers for. Default: one unique
    ///     host, so parallel tests never collide.
    init(baseURLs: [URL]? = nil, handler: @escaping Handler) {
        let urls = baseURLs ?? [URL(string: "http://stub-\(UUID().uuidString.lowercased()).test/v1")!]
        baseURL = urls[0]
        host = urls[0].host!
        keys = urls.map(StubURLProtocol.key)
        self.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: config)
        StubURLProtocol.register(self)
    }

    /// A server that answers `GET /models` with `models` and
    /// `POST /chat/completions` with `content` as the assistant message,
    /// naming the requested model as the one that answered.
    convenience init(models: [String], content: String = "ok") {
        self.init { req in
            if req.url.path.hasSuffix("/models") {
                return .json(status: 200, body: StubServer.modelsJSON(models))
            }
            // Echo the requested model, as a server that honours it does.
            let requested = (try? JSONSerialization.jsonObject(with: req.body ?? Data()))
                .flatMap { ($0 as? [String: Any])?["model"] as? String }
            return .json(status: 200, body: StubServer.completionJSON(content, model: requested))
        }
    }

    deinit { StubURLProtocol.unregister(keys, of: ObjectIdentifier(self)) }

    var received: [Received] {
        lock.lock(); defer { lock.unlock() }
        return _received
    }

    fileprivate func handle(_ r: Received) -> Reply {
        lock.lock(); _received.append(r); lock.unlock()
        return handler(r)
    }

    static func modelsJSON(_ ids: [String]) -> String {
        let items = ids.map { #"{"id":"\#($0)","object":"model","owned_by":"organization_owner"}"# }
        return #"{"object":"list","data":[\#(items.joined(separator: ","))]}"#
    }

    /// A completion body. `model` is the answering model; `nil` leaves the
    /// field out, as some servers do.
    /// `finishReason` nil leaves the field out, as some servers do.
    static func completionJSON(_ content: String, model: String? = nil,
                               finishReason: String? = "stop") -> String {
        let data = try! JSONEncoder().encode(content)
        let quoted = String(decoding: data, as: UTF8.self)
        let modelField = model.map { #""model":"\#($0)","# } ?? ""
        let finishField = finishReason.map { #","finish_reason":"\#($0)""# } ?? ""
        return #"""
        {"id":"chatcmpl-1","object":"chat.completion","created":1,\#(modelField)
         "choices":[{"index":0,"message":{"role":"assistant","content":\#(quoted)}\#(finishField)}],
         "usage":{"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}}
        """#
    }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    /// Held weakly: a strong reference here would keep every server alive,
    /// and releasing one inside `lock` would re-enter `unregister` from its
    /// `deinit` and deadlock on the non-recursive lock (seen 2026-11-30).
    private struct Weak { weak var server: StubServer? }
    nonisolated(unsafe) private static var servers: [String: Weak] = [:]

    static func key(_ url: URL) -> String { "\(url.host ?? ""):\(url.port ?? 80)" }

    static func register(_ s: StubServer) {
        lock.lock(); for k in s.keys { servers[k] = Weak(server: s) }; lock.unlock()
    }

    /// Removes only the keys still pointing at `server` (or at a dead one), so
    /// one server's teardown never unregisters another that reused the key.
    static func unregister(_ keys: [String], of server: ObjectIdentifier) {
        lock.lock(); defer { lock.unlock() }
        for k in keys {
            let current = servers[k]?.server
            if current == nil || ObjectIdentifier(current!) == server { servers[k] = nil }
        }
    }

    private static func server(for url: URL) -> StubServer? {
        lock.lock(); defer { lock.unlock() }
        return servers[key(url)]?.server
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let server = Self.server(for: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let received = StubServer.Received(
            method: request.httpMethod ?? "GET",
            url: url,
            body: request.httpBody ?? Self.read(request.httpBodyStream),
            headers: request.allHTTPHeaderFields ?? [:],
            timeout: request.timeoutInterval
        )
        switch server.handle(received) {
        case let .failure(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case let .json(status, body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
