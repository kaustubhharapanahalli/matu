// matu-mcp: a read-only Model Context Protocol (MCP) server over the
// Matu meetings folder, speaking newline-delimited JSON-RPC on stdio.
//
// stdout carries protocol messages only; every log line goes to stderr.
// All request handling lives in MatuCore's MCPServer; this file
// is only the stdio loop.

import Foundation
import MatuCore

let usage = """
    usage: matu-mcp [--root <meetings folder>]

    Serves the meetings recorded by Matu, read-only, to an MCP client over stdio.
    The folder is, in order: --root, then $MATU_ROOT, then the folder in the
    Matu settings, then ~/Meetings if the settings cannot be read.
    """

func logLine(_ line: String) {
    FileHandle.standardError.write(Data("matu-mcp: \(line)\n".utf8))
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--help"] || arguments == ["-h"] {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(0)
}

let resolution: MeetingsRootResolution
do {
    resolution = try MeetingsRootResolver.resolve(
        arguments: arguments,
        environment: ProcessInfo.processInfo.environment,
        currentDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
        loadSettings: { try SettingsStore().load() })
} catch {
    logLine("\(error)")
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}
resolution.log.forEach(logLine)
var isDirectory: ObjCBool = false
if !FileManager.default.fileExists(atPath: resolution.url.path, isDirectory: &isDirectory) {
    logLine("warning: \(resolution.url.path) does not exist yet; list_meetings will be empty")
} else if !isDirectory.boolValue {
    logLine("warning: \(resolution.url.path) is not a folder; every tool call will fail")
}

let server = MCPServer(store: MeetingStore(root: resolution.url), log: { logLine($0) })
let stdout = FileHandle.standardOutput
while let line = readLine(strippingNewline: true) {
    if let reply = server.handle(line) {
        stdout.write(Data((reply + "\n").utf8))
    }
}
exit(0)
