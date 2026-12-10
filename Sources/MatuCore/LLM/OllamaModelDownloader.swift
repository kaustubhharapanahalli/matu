import Foundation

/// A model Matu suggests downloading in Ollama.
public struct RecommendedModel: Hashable, Sendable {
    /// The name in Ollama's library, e.g. `gemma4:12b`.
    public var name: String
    /// The display name.
    public var label: String
    /// The download size as Ollama's library page gives it.
    public var size: String
    /// One sentence on when to choose it.
    public var note: String
}

/// The models Matu suggests, and the rules for names in Ollama's library.
///
/// Ollama has no catalogue interface: its library is a web page, and reading
/// that page from the app would break whenever the page changes. So Matu
/// suggests a short list it has measured, and downloads any other name the
/// user types.
public enum OllamaLibrary {
    /// Measured on a 32 GB Mac on 2026-12-09 with Ollama 0.40.21: Gemma 4
    /// 26B took 17.4 GB loaded at a 32,000-token context; Gemma 4 12B took
    /// 7.1 GB at Ollama's default context of 32,768. Sizes are from Ollama's
    /// library page the same day.
    public static let recommended: [RecommendedModel] = [
        RecommendedModel(name: "gemma4:26b-a4b", label: "Gemma 4 26B", size: "16 GB",
                         note: "The best summaries. Needs about 17 GB of free memory while it summarises."),
        RecommendedModel(name: "gemma4:12b", label: "Gemma 4 12B", size: "7.7 GB",
                         note: "Faster and needs about 7 GB, so it fits beside your other apps. "
                             + "Slightly weaker on names and numbers."),
    ]

    /// Why `name` cannot be an Ollama model name, or `nil` when it can.
    ///
    /// Accepted: `name`, `name:tag`, `namespace/name:tag`, and Hugging Face
    /// names such as `hf.co/user/repo:Q4_K_M`. Letters, digits, `.`, `_` and
    /// `-`; each part starts with a letter or digit; at most 200 characters.
    /// - Parameter name: The name as typed, without surrounding spaces.
    /// - Returns: A sentence for the user, or `nil`.
    public static func nameProblem(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return "Type a model name from Ollama's library, such as gemma4:12b." }
        if n.count > 200 { return "A model name is at most 200 characters." }
        let parts = n.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return "A model name has at most one colon, before its tag." }
        let path = parts[0].split(separator: "/", omittingEmptySubsequences: false)
        let pieces = path + (parts.count == 2 ? [parts[1]] : [])
        guard pieces.allSatisfy(isPiece) else {
            return "\"\(n)\" is not a model name. Use letters, digits, dots, dashes and underscores, as in gemma4:12b."
        }
        return nil
    }

    private static func isPiece(_ s: Substring) -> Bool {
        guard let first = s.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    /// The installed model that stands for `name`: the same name, `name:latest`
    /// for a name without a tag, or a variant made from it (`name-…`, such as
    /// `gemma4:26b-a4b-32k` for `gemma4:26b-a4b`). An exact name wins.
    /// - Parameters:
    ///   - name: A library name.
    ///   - installed: The names Ollama lists.
    /// - Returns: The installed name, or `nil`.
    public static func installedName(of name: String, in installed: [String]) -> String? {
        let exact = name.contains(":") ? name : name + ":latest"
        if let hit = installed.first(where: { $0 == name || $0 == exact }) { return hit }
        guard name.contains(":") else { return nil }
        return installed.sorted().first { $0.hasPrefix(name + "-") }
    }
}

/// Why a download failed, other than Ollama being unreachable.
public enum ModelDownloadError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The name was refused, by Matu before sending or by Ollama.
    case refused(model: String, reason: String)
    /// Ollama's reply ended before it said the download succeeded.
    case unfinished(model: String)

    /// A sentence for the user.
    public var description: String {
        switch self {
        case .refused(let model, let reason):
            return "Ollama could not download \"\(model)\": \(reason)"
        case .unfinished(let model):
            return "The download of \"\(model)\" stopped before it finished. Try again."
        }
    }
}

/// Where a download is, read from Ollama's progress lines.
public struct ModelDownloadProgress: Hashable, Sendable {
    /// Ollama's last status, such as `pulling manifest` or `verifying sha256 digest`.
    public var status: String = ""
    /// Bytes downloaded, over every layer seen so far.
    public var completed: Int64 = 0
    /// Bytes to download, over every layer seen so far.
    public var total: Int64 = 0
    /// `true` once Ollama has said `success`.
    public var isFinished = false
    private var layers: [String: (total: Int64, completed: Int64)] = [:]

    /// Nothing seen yet.
    public init() {}

    /// The share downloaded, 0…1; `nil` before any layer's size is known.
    public var fraction: Double? {
        if isFinished { return 1 }
        return total > 0 ? Double(completed) / Double(total) : nil
    }

    /// Reads one line of the reply.
    /// - Parameter line: One JSON object; blank lines are ignored.
    /// - Throws: ``ModelDownloadError/refused(model:reason:)`` (with an empty
    ///   model) for an error line, or for a line that is not a progress object.
    public mutating func apply(line: String) throws {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard let data = t.data(using: .utf8), let l = try? JSONDecoder().decode(Line.self, from: data) else {
            throw ModelDownloadError.refused(model: "", reason: "Ollama sent an unreadable reply: \(t.prefix(200))")
        }
        if let error = l.error { throw ModelDownloadError.refused(model: "", reason: error) }
        if let status = l.status {
            self.status = status
            if status == "success" { isFinished = true }
        }
        if let digest = l.digest, let size = l.total {
            layers[digest] = (size, l.completed ?? layers[digest]?.completed ?? 0)
            total = layers.values.reduce(0) { $0 + $1.total }
            completed = layers.values.reduce(0) { $0 + min($1.completed, $1.total) }
        }
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.status == b.status && a.completed == b.completed && a.total == b.total && a.isFinished == b.isFinished
    }

    public func hash(into h: inout Hasher) {
        h.combine(status); h.combine(completed); h.combine(total); h.combine(isFinished)
    }

    private struct Line: Decodable {
        var status: String?
        var digest: String?
        var total: Int64?
        var completed: Int64?
        var error: String?
    }
}

/// Downloads a model into Ollama through its `POST /api/pull`.
///
/// ```swift
/// let downloader = OllamaModelDownloader(baseURL: URL(string: "http://localhost:11434/v1")!)
/// try await downloader.download("gemma4:12b") { print($0.fraction ?? 0) }
/// ```
public struct OllamaModelDownloader: Sendable {
    /// The chat address, ending in `/v1`, as in Settings.
    public let baseURL: URL
    private let root: URL
    private let session: URLSession

    /// - Parameters:
    ///   - baseURL: The chat address ending in `/v1`.
    ///   - session: The URL session; inject a stub in tests.
    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
        root = baseURL.lastPathComponent == "v1" ? baseURL.deletingLastPathComponent() : baseURL
    }

    /// Downloads `model`, reporting progress after each line Ollama sends.
    ///
    /// - Parameters:
    ///   - model: A library name; checked with ``OllamaLibrary/nameProblem(_:)`` first.
    ///   - onProgress: Called with the progress so far.
    /// - Returns: The last progress, finished.
    /// - Throws: ``ModelDownloadError`` for a refused name, an error from
    ///   Ollama, or a reply that ends early; `ChatModelError.serverUnreachable`
    ///   when Ollama is not running; `CancellationError` when cancelled.
    @discardableResult
    public func download(_ model: String,
                         onProgress: @escaping @Sendable (ModelDownloadProgress) -> Void) async throws
        -> ModelDownloadProgress {
        let name = model.trimmingCharacters(in: .whitespaces)
        if let problem = OllamaLibrary.nameProblem(name) {
            throw ModelDownloadError.refused(model: name, reason: problem)
        }
        // A download can take a long time; only silence should end it.
        var request = URLRequest(url: root.appending(path: "api/pull"), timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "stream": true],
                                                      options: [.sortedKeys])
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as URLError where OpenAICompatibleClient.unreachableCodes.contains(error.code) {
            throw ChatModelError.serverUnreachable(baseURL)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = Data()
            for try await b in bytes { body.append(b) }
            let text = String(decoding: body, as: UTF8.self)
            let reason = (try? JSONDecoder().decode([String: String].self, from: body))?["error"] ?? text
            throw ModelDownloadError.refused(model: name, reason: reason)
        }
        var progress = ModelDownloadProgress()
        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                try progress.apply(line: line)
                onProgress(progress)
            }
        } catch ModelDownloadError.refused(_, let reason) {
            throw ModelDownloadError.refused(model: name, reason: reason)
        }
        guard progress.isFinished else { throw ModelDownloadError.unfinished(model: name) }
        return progress
    }
}
