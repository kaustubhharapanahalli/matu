import Foundation

/// Light or dark: which of the app's themes is in effect.
public enum Appearance: String, CaseIterable, Sendable {
    case light, dark
}

/// Why a token could not be read.
public enum DesignTokenError: Error, Equatable, Sendable {
    /// A file is not a JSON object.
    case malformed
    /// No token at this dotted path.
    case missing(String)
    /// Aliases at this path lead back to themselves.
    case aliasCycle(String)
    /// The token is not a colour (asked for a hex).
    case notAColor(String)
    /// The token is not a number, dimension or duration.
    case notANumber(String)
}

/// Reads the vendored design-token files: the light `tokens.json` and the dark
/// override `themes/dark.json`, both in Design Tokens Community Group format.
///
/// Only what Matu needs is implemented: dotted paths, `{a.b.c}` aliases,
/// colours (`$value.hex`), and numbers (`$value` as a number, a
/// `{value, unit}` dimension or duration, or an array of numbers). Dark mode
/// is the light tree with the dark file's tokens laid over it, so an alias in
/// the light file resolves to the dark value of its target.
public struct DesignTokens: @unchecked Sendable {
    private let light: [String: Any]
    private let dark: [String: Any]

    /// - Parameters:
    ///   - light: The contents of `tokens.json`.
    ///   - dark: The contents of `themes/dark.json`.
    /// - Throws: `DesignTokenError.malformed` when either is not a JSON object.
    public init(light: Data, dark: Data) throws {
        guard let l = try? JSONSerialization.jsonObject(with: light) as? [String: Any],
              let d = try? JSONSerialization.jsonObject(with: dark) as? [String: Any]
        else { throw DesignTokenError.malformed }
        self.light = l
        self.dark = Self.overlay(d, on: l)
    }

    /// The guide version the light file declares (`$extensions."ros.version"`).
    public var version: String? {
        (light["$extensions"] as? [String: Any])?["ros.version"] as? String
    }

    /// The resolved colour of a token.
    /// - Parameters:
    ///   - path: A dotted path such as `color.text.primary`.
    ///   - appearance: Which theme.
    /// - Returns: The hex string as written in the file, such as `#332A19`.
    /// - Throws: `DesignTokenError` when the path is missing, loops, or is not a colour.
    public func hex(_ path: String, appearance: Appearance) throws -> String {
        let value = try resolve(path, in: appearance == .light ? light : dark)
        guard let obj = value as? [String: Any], let hex = obj["hex"] as? String else {
            throw DesignTokenError.notAColor(path)
        }
        return hex
    }

    /// The resolved number of a token, in the light tree (scales do not change with theme).
    /// - Parameter path: A dotted path such as `type.app.m`.
    /// - Returns: The number; for a dimension or duration, its `value`.
    /// - Throws: `DesignTokenError` when the path is missing, loops, or is not a number.
    public func number(_ path: String) throws -> Double {
        let value = try resolve(path, in: light)
        if let n = value as? NSNumber, !(value is Bool) { return n.doubleValue }
        if let obj = value as? [String: Any], let n = obj["value"] as? NSNumber { return n.doubleValue }
        throw DesignTokenError.notANumber(path)
    }

    /// The resolved array of numbers of a token, such as a cubic Bézier.
    /// - Parameter path: A dotted path such as `motion.ease`.
    /// - Returns: The numbers in order.
    /// - Throws: `DesignTokenError` when the path is missing, loops, or is not a number array.
    public func numbers(_ path: String) throws -> [Double] {
        guard let arr = try resolve(path, in: light) as? [NSNumber] else {
            throw DesignTokenError.notANumber(path)
        }
        return arr.map(\.doubleValue)
    }

    private func resolve(_ path: String, in tree: [String: Any]) throws -> Any {
        var current = path
        var seen: Set<String> = []
        while true {
            guard seen.insert(current).inserted else { throw DesignTokenError.aliasCycle(path) }
            guard let node = Self.node(current, in: tree), let value = node["$value"] else {
                throw DesignTokenError.missing(current)
            }
            if let s = value as? String, s.hasPrefix("{"), s.hasSuffix("}") {
                current = String(s.dropFirst().dropLast())
                continue
            }
            return value
        }
    }

    private static func node(_ path: String, in tree: [String: Any]) -> [String: Any]? {
        var n: Any = tree
        for key in path.split(separator: ".") {
            guard let dict = n as? [String: Any], let next = dict[String(key)] else { return nil }
            n = next
        }
        return n as? [String: Any]
    }

    /// Lays `top` over `base`: a token (an object with `$value`) replaces the
    /// base token's value; a group merges key by key.
    private static func overlay(_ top: [String: Any], on base: [String: Any]) -> [String: Any] {
        var out = base
        for (key, value) in top {
            if let t = value as? [String: Any], let b = base[key] as? [String: Any] {
                if t["$value"] != nil {
                    out[key] = b.merging(t) { _, new in new }
                } else {
                    out[key] = overlay(t, on: b)
                }
            } else {
                out[key] = value
            }
        }
        return out
    }
}
