import Foundation

/// A read-only Model Context Protocol (MCP) server over a meetings folder.
///
/// It handles one JSON-RPC 2.0 message at a time and keeps no state between
/// messages, so the same input over the same files always gives the same
/// output. It reads only through `MeetingStore` and
/// `MeetingSearch` and never writes, moves or deletes anything.
///
/// The transport (newline-delimited stdio) lives in the `matu-mcp`
/// executable; this type only maps a line to a reply.
///
/// ```swift
/// let server = MCPServer(store: MeetingStore(root: meetingsFolder))
/// if let reply = server.handle(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#) {
///     print(reply)   // {"id":1,"jsonrpc":"2.0","result":{}}
/// }
/// ```
public struct MCPServer: Sendable {
    /// Protocol versions this server speaks, newest first. All use the
    /// `initialize` handshake.
    public static let supportedProtocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// The version offered when a client asks for one this server does not speak.
    public static let latestProtocolVersion = supportedProtocolVersions[0]

    /// `serverInfo.name` sent in reply to `initialize`.
    public static let serverName = "matu-mcp"
    /// `serverInfo.version`; matches `VERSION` in `scripts/bundle.sh`.
    public static let serverVersion = "0.1.0-beta.1"

    private let context: MCPToolContext
    private let log: @Sendable (String) -> Void

    /// Creates a server.
    /// - Parameters:
    ///   - store: The meetings folder, read-only.
    ///   - timeZone: The zone dates are shown in and bare `since` dates are read in.
    ///   - log: Receives diagnostic lines. The executable sends them to stderr,
    ///     never stdout.
    public init(store: MeetingStore, timeZone: TimeZone = .current,
                log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.context = MCPToolContext(store: store, timeZone: timeZone)
        self.log = log
    }

    /// Handles one line of input.
    /// - Parameter line: One JSON-RPC message, without its newline.
    /// - Returns: The response as a single line of JSON, or `nil` when none is
    ///   due (a notification, a response, or a blank line).
    public func handle(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let message: JSONValue
        do {
            message = try JSONValue.parse(trimmed)
        } catch {
            log("parse error: \(error)")
            return JSONRPC.error(id: .null, JSONRPCError(.parseError, "Parse error: the line is not valid JSON.")).serialized()
        }
        return reply(to: message)?.serialized()
    }

    // MARK: - Dispatch

    private func reply(to message: JSONValue) -> JSONValue? {
        guard case .object(let fields) = message else {
            let what = message.arrayValue != nil ? "Batches are not supported; send one message per line" : "A message must be a JSON object"
            return JSONRPC.error(id: .null, JSONRPCError(.invalidRequest, "Invalid Request: \(what)."))
        }
        let rawID = fields["id"]
        let id: JSONValue? = {
            switch rawID {
            case .string?, .number?: return rawID
            default: return nil
            }
        }()
        let invalid = { (why: String) in
            JSONRPC.error(id: id ?? .null, JSONRPCError(.invalidRequest, "Invalid Request: \(why)."))
        }

        guard fields["jsonrpc"] == .string("2.0") else { return invalid("\"jsonrpc\" must be \"2.0\"") }
        guard let methodValue = fields["method"] else {
            if rawID != nil, fields["result"] != nil || fields["error"] != nil {
                log("ignored a response to request \(rawID!.serialized()); this server sends no requests")
                return nil
            }
            return invalid("no \"method\"")
        }
        guard let method = methodValue.stringValue else { return invalid("\"method\" must be a string") }

        // A notification: never answered.
        guard rawID != nil else {
            if method != "notifications/initialized" && method != "notifications/cancelled" {
                log("ignored notification \(method)")
            }
            return nil
        }
        guard let id else { return invalid("\"id\" must be a string or a number") }

        let params: [String: JSONValue]
        switch fields["params"] {
        case nil: params = [:]
        case .object(let p)?: params = p
        default: return JSONRPC.error(id: id, .invalidParams("Invalid params: \"params\" must be an object."))
        }

        do {
            return JSONRPC.result(id: id, try dispatch(method, params))
        } catch let error as JSONRPCError {
            return JSONRPC.error(id: id, error)
        } catch {
            log("internal error in \(method): \(error)")
            return JSONRPC.error(id: id, JSONRPCError(.internalError, "Internal error: \(error)"))
        }
    }

    private func dispatch(_ method: String, _ params: [String: JSONValue]) throws -> JSONValue {
        switch method {
        case "initialize": return try initialize(params)
        case "ping": return .object([:])
        case "tools/list": return .object(["tools": .array(MatuTools.all.map(\.definition))])
        case "tools/call": return try callTool(params)
        default: throw JSONRPCError(.methodNotFound, "Method not found: \(method)")
        }
    }

    private func initialize(_ params: [String: JSONValue]) throws -> JSONValue {
        guard let requested = params["protocolVersion"]?.stringValue else {
            throw JSONRPCError.invalidParams("initialize: \"protocolVersion\" must be a string.")
        }
        let version = Self.supportedProtocolVersions.contains(requested) ? requested : Self.latestProtocolVersion
        if version != requested {
            log("client asked for protocol \(requested); offering \(version)")
        }
        return .object([
            "protocolVersion": .string(version),
            "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
            "serverInfo": .object([
                "name": .string(Self.serverName),
                "title": .string("Matu"),
                "version": .string(Self.serverVersion),
            ]),
            "instructions": .string("Read-only access to meetings recorded by Matu. Use list_meetings or search_meetings to find a meeting id, then get_meeting for its summary, notes and transcript. Nothing can be changed through this server."),
        ])
    }

    private func callTool(_ params: [String: JSONValue]) throws -> JSONValue {
        guard let name = params["name"]?.stringValue else {
            throw JSONRPCError.invalidParams("tools/call: \"name\" must be a string.")
        }
        guard let tool = MatuTools.all.first(where: { $0.name == name }) else {
            throw JSONRPCError.invalidParams("Unknown tool: \(name)")
        }
        let arguments: [String: JSONValue]
        switch params["arguments"] {
        case nil: arguments = [:]
        case .object(let a)?: arguments = a
        default: throw JSONRPCError.invalidParams("tools/call: \"arguments\" must be an object.")
        }
        let validated = try tool.validate(arguments, timeZone: context.timeZone)

        let outcome: ToolOutcome
        do {
            outcome = try tool.run(validated, context)
        } catch let error as StoreError {
            outcome = .failure(error.description)
        } catch let error as SearchError {
            outcome = .failure("Search failed: \(error)")
        }
        switch outcome {
        case .success(let content):
            return .object([
                "content": .array([.object(["type": .string("text"), "text": .string(content.serialized())])]),
                "structuredContent": content,
                "isError": .bool(false),
            ])
        case .failure(let reason):
            log("\(name) failed: \(reason)")
            return .object([
                "content": .array([.object(["type": .string("text"), "text": .string(reason)])]),
                "isError": .bool(true),
            ])
        }
    }
}
