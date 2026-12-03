import Foundation
import Testing
@testable import MatuCore

/// Shared helpers for the MCP server tests.
enum MCPFixtures {
    /// `Tests/MatuCoreTests/Fixtures/mcp`.
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/mcp", isDirectory: true)

    /// The fixture meetings folder in the source tree. Tests never point a
    /// server at it directly; they use `copyMeetings(into:)`.
    static let meetings = directory.appendingPathComponent("meetings", isDirectory: true)

    static let utc = TimeZone(identifier: "UTC")!

    /// Copies the fixture meetings folder into `root` and returns the copy.
    static func copyMeetings(into root: TempRoot) throws -> URL {
        let copy = root.url.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.copyItem(at: meetings, to: copy)
        return copy
    }

    /// A server over a fresh copy of the fixture meetings, with UTC dates.
    static func server(_ root: TempRoot, log: @escaping @Sendable (String) -> Void = { _ in }) throws -> MCPServer {
        MCPServer(store: MeetingStore(root: try copyMeetings(into: root)), timeZone: utc, log: log)
    }

    /// Reads a fixture file as lines, dropping a trailing empty line.
    static func lines(_ name: String) throws -> [String] {
        let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }
}

/// Collects log lines from a server, safely across threads.
final class LogSink: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var lines: [String] { lock.withLock { storage } }
    func append(_ line: String) { lock.withLock { storage.append(line) } }
}

extension MCPServer {
    /// Sends one request and parses the response; fails the test if there is none.
    func respond(_ json: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> JSONValue {
        let line = try #require(handle(json), "expected a response to \(json)", sourceLocation: sourceLocation)
        return try JSONValue.parse(line)
    }

    /// Calls a tool and returns the whole JSON-RPC response.
    func callTool(_ name: String, _ arguments: String = "{}", id: Int = 1) throws -> JSONValue {
        try respond(#"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#)
    }
}

extension JSONValue {
    /// `error.code` of a JSON-RPC error response.
    var errorCode: Int? { self["error"]?["code"]?.intValue }

    /// The parsed `structuredContent` of a tool result.
    var structured: JSONValue? { self["result"]?["structuredContent"] }

    /// The first text content block of a tool result.
    var firstText: String? { self["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue }

    var isToolError: Bool { self["result"]?["isError"] == .bool(true) }
}

/// Every file under `root` with its bytes and modification date, for the
/// read-only check.
func snapshot(_ root: URL) throws -> [String: (Data, Date)] {
    var result: [String: (Data, Date)] = [:]
    let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
    guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return result }
    for case let url as URL in walker {
        let values = try url.resourceValues(forKeys: Set(keys))
        let relative = String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count))
        if values.isRegularFile == true {
            result[relative] = (try Data(contentsOf: url), values.contentModificationDate ?? .distantPast)
        } else {
            result[relative + "/"] = (Data(), values.contentModificationDate ?? .distantPast)
        }
    }
    return result
}
