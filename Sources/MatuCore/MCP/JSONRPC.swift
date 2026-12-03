import Foundation

/// The JSON-RPC 2.0 error codes the MCP server sends.
///
/// They are the standard codes from the JSON-RPC 2.0 specification, which MCP
/// uses unchanged for protocol failures. Tool failures are not JSON-RPC
/// errors: they come back as a tool result with `isError: true`.
public enum JSONRPCErrorCode: Int, Sendable, CaseIterable {
    /// The line is not well-formed JSON.
    case parseError = -32700
    /// Well-formed JSON that is not a valid request object (also used for batches).
    case invalidRequest = -32600
    /// No such method.
    case methodNotFound = -32601
    /// The method exists but its params are wrong (including an unknown tool
    /// name or arguments that break the tool's input schema).
    case invalidParams = -32602
    /// A fault in the server itself.
    case internalError = -32603
}

/// A JSON-RPC error raised while handling a request, turned into an error response.
public struct JSONRPCError: Error, Hashable, Sendable {
    /// The JSON-RPC error code.
    public var code: JSONRPCErrorCode
    /// The reason, sent as `error.message`.
    public var message: String
    /// Optional structured detail, sent as `error.data`.
    public var data: JSONValue?

    /// Creates an error.
    /// - Parameters:
    ///   - code: The error code.
    ///   - message: A one-sentence reason a person can read.
    ///   - data: Optional structured detail.
    public init(_ code: JSONRPCErrorCode, _ message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    static func invalidParams(_ message: String) -> JSONRPCError { JSONRPCError(.invalidParams, message) }
}

/// Builds JSON-RPC 2.0 response objects.
enum JSONRPC {
    static func result(id: JSONValue, _ result: JSONValue) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id, "result": result])
    }

    /// An error response. `id` is `.null` when the request's id could not be read.
    static func error(id: JSONValue, _ error: JSONRPCError) -> JSONValue {
        var body: [String: JSONValue] = ["code": .number(Double(error.code.rawValue)), "message": .string(error.message)]
        if let data = error.data { body["data"] = data }
        return .object(["jsonrpc": .string("2.0"), "id": id, "error": .object(body)])
    }
}
