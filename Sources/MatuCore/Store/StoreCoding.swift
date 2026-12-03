import Foundation

/// JSON encoding shared by every file the store writes.
///
/// Dates are ISO-8601 in UTC with exactly three fractional digits, for
/// example `2026-11-30T00:53:20.123Z`. The instant is rounded to the nearest
/// millisecond before formatting, and parsing rebuilds it from whole seconds
/// plus milliseconds, so load → save never drifts by a millisecond (Foundation's
/// own fractional ISO-8601 style truncates, and a parsed `x.123` can then
/// re-format as `x.122`).
enum StoreCoding {
    /// The folder-format version this code writes and the newest it reads.
    static let schemaVersion = 1

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatDate(date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an ISO-8601 date: \(text)")
            }
            return date
        }
        return decoder
    }

    /// `yyyy-MM-ddTHH:mm:ss.SSSZ` in UTC, rounded to the millisecond.
    static func formatDate(_ date: Date) -> String {
        let totalMillis = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let (seconds, millis) = floorDivMod(totalMillis, 1000)
        let whole = Date(timeIntervalSince1970: TimeInterval(seconds))
            .formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "UTC")!))
        // `whole` ends in "Z"; insert the milliseconds before it.
        let millisText = String(format: "%03lld", millis)
        return String(whole.dropLast()) + "." + millisText + "Z"
    }

    /// Parses ISO-8601 with or without fractional seconds, any UTC offset.
    static func parseDate(_ text: String) -> Date? {
        var base = text
        var fraction: Double = 0
        if let dot = text.firstIndex(of: ".") {
            let digits = text[text.index(after: dot)...].prefix(while: \.isASCII).prefix(while: \.isNumber)
            guard !digits.isEmpty, let value = Double("0." + digits) else { return nil }
            fraction = value
            base = String(text[..<dot]) + String(text[text.index(after: dot)...].dropFirst(digits.count))
        }
        guard let whole = try? Date(base, strategy: Date.ISO8601FormatStyle()) else { return nil }
        // Rebuild from integer milliseconds so the value re-formats identically.
        let millis = (fraction * 1000).rounded()
        return Date(timeIntervalSince1970: (whole.timeIntervalSince1970 * 1000 + millis) / 1000)
    }

    private static func floorDivMod(_ a: Int64, _ b: Int64) -> (Int64, Int64) {
        var q = a / b
        var r = a % b
        if r < 0 { q -= 1; r += b }
        return (q, r)
    }
}

/// `meeting.json` on disk: the `Meeting` fields plus a top-level
/// `schemaVersion`, flattened into one object.
struct StoredMeeting: Codable {
    var schemaVersion: Int
    var meeting: Meeting

    private enum CodingKeys: String, CodingKey { case schemaVersion }

    init(meeting: Meeting) {
        self.schemaVersion = StoreCoding.schemaVersion
        self.meeting = meeting
    }

    func encode(to encoder: Encoder) throws {
        try meeting.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Files written before the store block existed carry no version; the
        // format they used is exactly version 1, so they read as version 1.
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        meeting = try Meeting(from: decoder)
    }
}

/// Only the version, decoded first so a newer file fails on its version and
/// not on whatever field it added.
struct SchemaHeader: Decodable {
    var schemaVersion: Int?
}
