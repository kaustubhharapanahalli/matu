import Foundation

/// A JSON value, as carried in a JSON-RPC message.
///
/// The MCP server builds and reads messages as `JSONValue` trees rather than
/// `Codable` types, because JSON-RPC lets `id` be a string or a number and
/// tool arguments are free-form objects checked against a schema.
///
/// `serialized()` is canonical: object keys sorted, no whitespace, no line
/// breaks. The same value therefore always gives the same bytes, which the
/// determinism test relies on, and every message fits on one stdio line.
///
/// ```swift
/// let value = try JSONValue.parse(#"{"id":1,"method":"ping"}"#)
/// value["method"]            // .string("ping")
/// value.serialized()         // {"id":1,"method":"ping"}
/// ```
public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// Text that is not one well-formed JSON value.
    public struct ParseError: Error, Hashable, Sendable, CustomStringConvertible {
        /// What the parser reported.
        public var reason: String
        /// The parser's reason, unchanged.
        public var description: String { reason }
    }

    // MARK: - Parsing

    /// Parses one JSON value (an object, array, or a bare scalar).
    /// - Parameter text: UTF-8 JSON text.
    /// - Returns: The value.
    /// - Throws: `JSONValue.ParseError` when `text` is not well-formed JSON.
    public static func parse(_ text: String) throws -> JSONValue {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
        } catch {
            throw ParseError(reason: (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
                ?? error.localizedDescription)
        }
        return try convert(object)
    }

    private static func convert(_ any: Any) throws -> JSONValue {
        switch any {
        case is NSNull:
            return .null
        case let number as NSNumber:
            // JSONSerialization returns booleans as NSNumber too; the type id tells them apart.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            return .number(number.doubleValue)
        case let string as String:
            return .string(string)
        case let array as [Any]:
            return .array(try array.map(convert))
        case let dict as [String: Any]:
            return .object(try dict.mapValues(convert))
        default:
            throw ParseError(reason: "Unsupported JSON element \(type(of: any))")
        }
    }

    // MARK: - Access

    /// The member named `key` of an object; `nil` for a missing key or a non-object.
    public subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { return members[key] }
        return nil
    }

    /// The string, or `nil` if this is not a string.
    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// The members, or `nil` if this is not an object.
    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// The elements, or `nil` if this is not an array.
    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// The number as an `Int` when it is a whole number in `Int` range; `nil` otherwise.
    public var intValue: Int? {
        guard case .number(let d) = self, d.isFinite, d == d.rounded(),
              d >= -9_007_199_254_740_992, d <= 9_007_199_254_740_992 else { return nil }
        return Int(d)
    }

    // MARK: - Serialising

    /// Canonical one-line JSON: keys sorted by their UTF-8 bytes, no spaces,
    /// control characters escaped, other characters written as UTF-8.
    /// - Returns: The JSON text. It never contains a line break.
    public func serialized() -> String {
        var out = ""
        write(into: &out)
        return out
    }

    private func write(into out: inout String) {
        switch self {
        case .null:
            out += "null"
        case .bool(let b):
            out += b ? "true" : "false"
        case .number(let d):
            out += Self.format(d)
        case .string(let s):
            Self.writeString(s, into: &out)
        case .array(let items):
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                item.write(into: &out)
            }
            out += "]"
        case .object(let members):
            out += "{"
            // Byte order, not locale order, so the output never depends on the machine.
            let keys = members.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
            for (i, key) in keys.enumerated() {
                if i > 0 { out += "," }
                Self.writeString(key, into: &out)
                out += ":"
                members[key]!.write(into: &out)
            }
            out += "}"
        }
    }

    private static func format(_ d: Double) -> String {
        // JSON has no NaN or infinity; the server never builds them, but never emit invalid JSON.
        guard d.isFinite else { return "null" }
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        return "\(d)"
    }

    private static func writeString(_ s: String, into out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\u{2028}": out += "\\u2028"
            case "\u{2029}": out += "\\u2029"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}
