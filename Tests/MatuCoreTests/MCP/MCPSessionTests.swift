import Foundation
import Testing
@testable import MatuCore

/// A whole client session, scripted in `Fixtures/mcp/session.input.jsonl`:
/// initialize, initialized, tools/list, each tool, an unknown meeting, bad
/// arguments, an unknown method, a line that is not JSON, and a ping after it.
/// `session.expected.jsonl` holds the expected reply lines, in order.
@Suite("MCP scripted session")
struct MCPSessionTests {
    /// Runs every input line through the server and keeps the replies.
    static func run(_ server: MCPServer) throws -> [String] {
        try MCPFixtures.lines("session.input.jsonl").compactMap(server.handle)
    }

    @Test("A scripted session gives exactly the expected replies")
    func scriptedSession() throws {
        let tmp = try TempRoot()
        let replies = try Self.run(MCPFixtures.server(tmp))
        let expected = try MCPFixtures.lines("session.expected.jsonl")
        #expect(replies.count == expected.count, "one reply per request; none for the notification")
        for (i, (got, want)) in zip(replies, expected).enumerated() {
            #expect(got == want, "reply \(i + 1) differs")
        }
    }

    @Test("The same session over the same files gives byte-identical output")
    func deterministic() throws {
        let a = try TempRoot(), b = try TempRoot()
        let server = try MCPFixtures.server(a)
        let first = try Self.run(server)
        let second = try Self.run(server)
        let otherCopy = try Self.run(MCPFixtures.server(b))
        #expect(first == second)
        #expect(first == otherCopy, "output does not depend on where the meetings folder is")
    }

    @Test("A full session leaves the meetings folder byte-identical")
    func readOnly() throws {
        let tmp = try TempRoot()
        let root = try MCPFixtures.copyMeetings(into: tmp)
        let before = try snapshot(root)
        let server = MCPServer(store: MeetingStore(root: root, trash: RefusingTrash()), timeZone: MCPFixtures.utc)
        _ = try Self.run(server)
        // Every get_meeting and search, on every meeting, for good measure.
        for id in ["2026-11-30_140000_abcd", "2026-11-28_093000_ef01", "2026-11-20_160000_9a9a", "broken-folder"] {
            _ = try server.callTool("get_meeting", #"{"id":"\#(id)"}"#)
        }
        _ = try server.callTool("search_meetings", #"{"query":"the"}"#)
        let after = try snapshot(root)
        #expect(after.keys.sorted() == before.keys.sorted(), "no file added or removed")
        for (path, (data, modified)) in before {
            #expect(after[path]?.0 == data, "\(path) changed")
            #expect(after[path]?.1 == modified, "\(path) was rewritten")
        }
    }
}

/// A trash can that fails the test if anything is ever sent to it.
struct RefusingTrash: TrashCan {
    func trash(_ item: URL) throws -> URL? {
        Issue.record("the MCP server tried to move \(item.path) to the Trash")
        throw CocoaError(.featureUnsupported)
    }
}

/// Launches the built `matu-mcp` and talks to it over real pipes.
@Suite("MCP executable end to end")
struct MCPExecutableTests {
    final class Marker {}

    /// `matu-mcp` next to the test bundle in the build products folder.
    static var binary: URL {
        Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appendingPathComponent("matu-mcp")
    }

    struct Run {
        var stdout: String
        var stderr: String
        var status: Int32
    }

    static func launch(_ arguments: [String], input: String) throws -> Run {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = ["TZ": "UTC", "PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        // A server that never exits must fail this test, not freeze the run:
        // stopping it ends both pipes, so the reads below return.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
        defer { watchdog.cancel() }
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()   // end of input: the server exits
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        let err = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(stdout: String(decoding: out, as: UTF8.self), stderr: String(decoding: err, as: UTF8.self),
                   status: process.terminationStatus)
    }

    @Test("The built binary answers the scripted session on stdout, logs on stderr, and exits 0 at end of input")
    func session() throws {
        try #require(FileManager.default.isExecutableFile(atPath: Self.binary.path),
                     "matu-mcp is not built at \(Self.binary.path). Run swift build before swift test.")
        let tmp = try TempRoot()
        let root = try MCPFixtures.copyMeetings(into: tmp)
        let before = try snapshot(root)
        let input = try MCPFixtures.lines("session.input.jsonl").joined(separator: "\n") + "\n"
        let run = try Self.launch(["--root", root.path], input: input)

        #expect(run.status == 0)
        var lines = run.stdout.components(separatedBy: "\n")
        #expect(lines.last == "", "stdout ends with a newline")
        lines.removeLast()
        #expect(lines == (try MCPFixtures.lines("session.expected.jsonl")))
        for line in lines { #expect((try? JSONValue.parse(line)) != nil, "stdout carries only JSON: \(line)") }
        #expect(run.stderr.contains("(from --root)"))
        #expect(run.stderr.contains("parse error"))
        let after = try snapshot(root)
        #expect(after.keys.sorted() == before.keys.sorted())
        for (path, (data, _)) in before { #expect(after[path]?.0 == data, "\(path) changed") }
    }

    @Test("A bad command line exits 2 with usage on stderr and nothing on stdout")
    func badArguments() throws {
        try #require(FileManager.default.isExecutableFile(atPath: Self.binary.path),
                     "matu-mcp is not built at \(Self.binary.path). Run swift build before swift test.")
        let run = try Self.launch(["--root"], input: "")
        #expect(run.status == 2)
        #expect(run.stdout.isEmpty)
        #expect(run.stderr.contains("usage: matu-mcp"))
    }
}
