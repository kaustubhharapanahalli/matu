import Foundation
import Testing
@testable import MatuCore

/// Message parsing, dispatch and every JSON-RPC error code.
@Suite("MCP server protocol")
struct MCPServerTests {
    // MARK: initialize and version negotiation

    @Test("initialize echoes a supported protocol version and declares only tools")
    func initializeEchoes() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        for version in MCPServer.supportedProtocolVersions {
            let r = try server.respond(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"\#(version)","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#)
            #expect(r["result"]?["protocolVersion"] == .string(version))
            #expect(r["result"]?["capabilities"] == .object(["tools": .object(["listChanged": .bool(false)])]))
            #expect(r["result"]?["serverInfo"]?["name"] == .string("matu-mcp"))
            #expect(r["id"] == .number(1))
        }
    }

    @Test("initialize with an unsupported version answers with the latest supported one")
    func initializeNegotiates() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        let r = try server.respond(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01","capabilities":{}}}"#)
        #expect(r["result"]?["protocolVersion"] == .string(MCPServer.latestProtocolVersion))
        #expect(MCPServer.latestProtocolVersion == "2025-11-25")
        #expect(r["id"] == .string("a"))
    }

    @Test("initialize without a protocolVersion string is invalid params (-32602)")
    func initializeMissingVersion() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        let r = try server.respond(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":7}}"#)
        #expect(r.errorCode == -32602)
        #expect(r["id"] == .number(2))
    }

    @Test("ping answers an empty result")
    func ping() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":"123","method":"ping"}"#)
        #expect(r == .object(["jsonrpc": .string("2.0"), "id": .string("123"), "result": .object([:])]))
    }

    // MARK: notifications

    @Test("Notifications get no response, known or not")
    func notificationsSilent() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        #expect(server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(server.handle(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#) == nil)
        #expect(server.handle(#"{"jsonrpc":"2.0","method":"no/such/method"}"#) == nil)
    }

    @Test("A response sent to the server gets no response")
    func responsesIgnored() throws {
        let tmp = try TempRoot()
        #expect(try MCPFixtures.server(tmp).handle(#"{"jsonrpc":"2.0","id":5,"result":{}}"#) == nil)
    }

    // MARK: error codes

    @Test("Unknown method is -32601 with the request id")
    func unknownMethod() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":9,"method":"resources/list"}"#)
        #expect(r.errorCode == -32601)
        #expect(r["id"] == .number(9))
        #expect(r["error"]?["message"]?.stringValue?.contains("resources/list") == true)
    }

    @Test("Text that is not JSON is -32700 with a null id, and the server keeps answering")
    func parseError() throws {
        let tmp = try TempRoot()
        let log = LogSink()
        let server = try MCPFixtures.server(tmp, log: log.append)
        let r = try server.respond(#"{"jsonrpc":"2.0","id":1,"method":"#)
        #expect(r.errorCode == -32700)
        #expect(r["id"] == .null)
        #expect(log.lines.contains { $0.contains("parse error") })
        #expect(try server.respond(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)["result"] == .object([:]))
    }

    @Test("Valid JSON that is not a request is -32600", arguments: [
        #"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#,   // batch: not supported
        #"42"#,
        #"{"id":1,"method":"ping"}"#,                     // no jsonrpc
        #"{"jsonrpc":"1.0","id":1,"method":"ping"}"#,
        #"{"jsonrpc":"2.0","id":1,"method":3}"#,
        #"{"jsonrpc":"2.0","id":null,"method":"ping"}"#,  // MCP forbids a null id
        #"{"jsonrpc":"2.0","id":{"x":1},"method":"ping"}"#,
    ])
    func invalidRequest(line: String) throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(line)
        #expect(r.errorCode == -32600)
    }

    @Test("Invalid Request keeps the id when it could be read")
    func invalidRequestKeepsID() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":"k","method":3}"#)
        #expect(r["id"] == .string("k"))
    }

    @Test("params that are not an object are -32602")
    func paramsNotObject() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":[1]}"#)
        #expect(r.errorCode == -32602)
    }

    @Test("A blank line gets no response")
    func blankLine() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        #expect(server.handle("") == nil)
        #expect(server.handle("   \r") == nil)
    }

    @Test("Every response is a single line")
    func singleLine() throws {
        let tmp = try TempRoot()
        let server = try MCPFixtures.server(tmp)
        let line = try #require(server.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_meeting","arguments":{"id":"2026-11-30_140000_abcd"}}}"#))
        #expect(!line.contains("\n"))
        #expect(!line.contains("\r"))
    }

    // MARK: tools/list

    @Test("tools/list names the three tools, each with an object input schema and read-only annotations")
    func toolsList() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = try #require(r["result"]?["tools"]?.arrayValue)
        #expect(tools.compactMap { $0["name"]?.stringValue } == ["list_meetings", "get_meeting", "search_meetings"])
        for tool in tools {
            #expect(tool["inputSchema"]?["type"] == .string("object"))
            #expect(tool["inputSchema"]?["additionalProperties"] == .bool(false))
            #expect(tool["annotations"]?["readOnlyHint"] == .bool(true))
            #expect(tool["annotations"]?["destructiveHint"] == .bool(false))
            #expect(tool["description"]?.stringValue?.isEmpty == false)
        }
        #expect(tools[1]["inputSchema"]?["required"] == .array([.string("id")]))
        #expect(tools[2]["inputSchema"]?["required"] == .array([.string("query")]))
    }

    // MARK: tools/call protocol errors

    @Test("tools/call for an unknown tool is -32602")
    func unknownTool() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool("delete_meeting", #"{"id":"x"}"#)
        #expect(r.errorCode == -32602)
        #expect(r["error"]?["message"]?.stringValue == "Unknown tool: delete_meeting")
    }

    @Test("tools/call without a name is -32602")
    func toolWithoutName() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"arguments":{}}}"#)
        #expect(r.errorCode == -32602)
    }

    @Test("Arguments that break the input schema are -32602", arguments: [
        ("list_meetings", #"{"limit":"5"}"#),
        ("list_meetings", #"{"limit":0}"#),
        ("list_meetings", #"{"limit":2.5}"#),
        ("list_meetings", #"{"since":"yesterday"}"#),
        ("list_meetings", #"{"since":"2026-02-30"}"#),
        ("list_meetings", #"{"since":"2026-11-30T10:00:00"}"#),   // no offset: ambiguous
        ("list_meetings", #"{"colour":"red"}"#),
        ("get_meeting", #"{}"#),
        ("get_meeting", #"{"id":5}"#),
        ("get_meeting", #"{"id":"x","include":["audio"]}"#),
        ("get_meeting", #"{"id":"x","include":"summary"}"#),
        ("get_meeting", #"{"id":"x","include":["summary","summary"]}"#),
        ("search_meetings", #"{}"#),
        ("search_meetings", #"{"query":""}"#),
        ("search_meetings", #"{"query":"x","limit":-1}"#),
    ])
    func invalidArguments(tool: String, arguments: String) throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).callTool(tool, arguments)
        #expect(r.errorCode == -32602, "\(tool) \(arguments) gave \(r.serialized())")
    }

    @Test("arguments that are not an object are -32602")
    func argumentsNotObject() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_meetings","arguments":[]}}"#)
        #expect(r.errorCode == -32602)
    }

    @Test("Missing arguments count as an empty object")
    func argumentsOmitted() throws {
        let tmp = try TempRoot()
        let r = try MCPFixtures.server(tmp).respond(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_meetings"}}"#)
        #expect(r["result"]?["isError"] == .bool(false))
    }
}
