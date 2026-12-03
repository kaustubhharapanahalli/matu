import Foundation
import Testing
@testable import MatuCore

/// Fixture access for the summarisation tests. Files live in
/// `Tests/MatuCoreTests/Fixtures/summary/` and are read by path, so the
/// test target needs no declared resources.
enum SummaryFixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()      // Summary/
        .deletingLastPathComponent()      // MatuCoreTests/
        .appendingPathComponent("Fixtures/summary", isDirectory: true)

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    static func text(_ name: String) throws -> String {
        try String(contentsOf: url(name), encoding: .utf8)
    }

    static func transcript() throws -> [TranscriptSegment] {
        try JSONDecoder().decode([TranscriptSegment].self, from: Data(contentsOf: url("transcript.json")))
    }

    static func notes() throws -> [NoteLine] {
        try JSONDecoder().decode([NoteLine].self, from: Data(contentsOf: url("notes.json")))
    }

    /// Meeting length of the fixture transcript, in seconds.
    static let duration: Double = 300

    /// Compares `actual` with the snapshot file `name`. With
    /// `MATU_RECORD_SNAPSHOTS=1` it (re)writes the file instead and records
    /// an issue, so a recording run can never pass silently.
    static func assertSnapshot(_ actual: String, _ name: String,
                               sourceLocation: SourceLocation = #_sourceLocation) throws {
        if ProcessInfo.processInfo.environment["MATU_RECORD_SNAPSHOTS"] == "1" {
            try actual.write(to: url(name), atomically: true, encoding: .utf8)
            Issue.record("recorded snapshot \(name); review it and rerun without MATU_RECORD_SNAPSHOTS",
                         sourceLocation: sourceLocation)
            return
        }
        let expected = try text(name)
        #expect(actual == expected, "differs from snapshot \(name)", sourceLocation: sourceLocation)
    }
}

/// Renders chat messages as text, for snapshots and readable failures.
func renderMessages(_ messages: [ChatMessage]) -> String {
    messages.map { "### \($0.role.rawValue)\n\($0.content)\n" }.joined(separator: "\n")
}

/// A scripted `ChatModel` for the summariser tests: records every request and
/// answers from a queue of canned results. Running out of answers is a test
/// failure, never a silent empty reply.
final class ScriptedSummaryChat: ChatModel, @unchecked Sendable {
    enum Reply {
        case text(String)
        case error(any Error)
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var _requests: [ChatRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    var requests: [ChatRequest] { lock.withLock { _requests } }

    func listModels() async throws -> [String] { ["fixture-model"] }

    func complete(_ request: ChatRequest) async throws -> String {
        let reply: Reply? = lock.withLock {
            _requests.append(request)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        switch reply {
        case .text(let s): return s
        case .error(let e): throw e
        case nil:
            Issue.record("ScriptedSummaryChat ran out of replies at request \(requests.count)")
            throw ChatModelError.badResponse("no scripted reply")
        }
    }
}
