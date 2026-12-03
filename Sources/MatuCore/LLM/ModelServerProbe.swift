import Foundation

/// The outcome of probing one model server address.
public enum ProbeResult: Equatable, Sendable {
    /// The server answered `/models` with these IDs, in server order.
    case reachable(models: [String])
    /// The server could not be used, for the stated reason.
    case failed(ChatModelError)
    /// A failure outside `ChatModelError` (for example a cancelled task or a
    /// malformed address), described in words.
    case otherError(String)

    /// `true` only for `.reachable`.
    public var isReachable: Bool {
        if case .reachable = self { return true }
        return false
    }

    /// The listed models, or empty when not reachable.
    public var models: [String] {
        if case let .reachable(models) = self { return models }
        return []
    }
}

/// A preset server that answered during `ModelServerProbe.detect`.
public struct DetectedServer: Equatable, Sendable {
    /// The preset whose default address answered.
    public var preset: ModelServerPreset
    /// The address that answered, ending in `/v1`.
    public var baseURL: URL
    /// The model names the server listed.
    public var models: [String]

    /// Creates a result; every parameter sets the property of the same name.
    public init(preset: ModelServerPreset, baseURL: URL, models: [String]) {
        self.preset = preset
        self.baseURL = baseURL
        self.models = models
    }
}

/// Checks whether model servers answer. Backs the Settings "Test connection"
/// button and first-run detection of LM Studio, Ollama and MLX.
///
/// Probing never throws: every outcome, including "nothing there", is a
/// `ProbeResult` value the UI can show.
public enum ModelServerProbe {
    /// Asks one server for its model list.
    ///
    /// - Parameters:
    ///   - baseURL: Server address ending in `/v1`.
    ///   - session: The URL session to use.
    ///   - timeout: Seconds to wait before calling the server unreachable.
    /// - Returns: `.reachable` with the models, or the failure.
    public static func probe(_ baseURL: URL, session: URLSession = .shared,
                             timeout: TimeInterval = 5) async -> ProbeResult {
        let client = OpenAICompatibleClient(baseURL: baseURL, session: session, timeout: timeout)
        do {
            return .reachable(models: try await client.listModels())
        } catch let error as ChatModelError {
            return .failed(error)
        } catch {
            return .otherError(String(describing: error))
        }
    }

    /// Probes each preset's default address at the same time and returns the
    /// ones that answered.
    ///
    /// - Parameters:
    ///   - presets: Presets to try. `.custom` has no default address and is
    ///     skipped without a request.
    ///   - session: The URL session to use.
    ///   - timeout: Per-server timeout in seconds. Short by default, since a
    ///     local server that is running answers at once.
    /// - Returns: Reachable servers in the order of `presets`, so the result
    ///   does not depend on which server answered first.
    public static func detect(presets: [ModelServerPreset] = ModelServerPreset.allCases,
                              session: URLSession = .shared,
                              timeout: TimeInterval = 2) async -> [DetectedServer] {
        let targets = presets.enumerated().compactMap { index, preset in
            preset.defaultBaseURL.map { (index, preset, $0) }
        }
        let found = await withTaskGroup(of: (Int, DetectedServer?).self) { group in
            for (index, preset, url) in targets {
                group.addTask {
                    let result = await probe(url, session: session, timeout: timeout)
                    guard case let .reachable(models) = result else { return (index, nil) }
                    return (index, DetectedServer(preset: preset, baseURL: url, models: models))
                }
            }
            var all: [(Int, DetectedServer)] = []
            for await (index, server) in group {
                if let server { all.append((index, server)) }
            }
            return all
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
