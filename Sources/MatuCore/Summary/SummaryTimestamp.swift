import Foundation

/// Clock-time text used inside the summariser: `mm:ss` under an hour,
/// `h:mm:ss` from an hour on.
///
/// Kept internal on purpose. The app-wide public formatter belongs to another
/// block; this one exists so the prompt and the summary parser agree on one
/// exact format without depending on it.
enum SummaryTimestamp {
    /// Formats seconds as `mm:ss` (or `h:mm:ss` past an hour), flooring
    /// fractions. Negative or non-finite input formats as `00:00`.
    static func format(_ seconds: Double) -> String {
        let total = seconds.isFinite && seconds > 0 ? Int(seconds.rounded(.down)) : 0
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    /// Parses `m:ss`, `mm:ss` (minutes may exceed 59) or `h:mm:ss` into seconds.
    /// Returns `nil` for anything else, including seconds or (in `h:mm:ss`)
    /// minutes of 60 or more, and seconds not written with two digits.
    static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(p) else { return nil }
            numbers.append(n)
        }
        guard parts.last!.count == 2, numbers.last! < 60 else { return nil }
        if parts.count == 3 {
            guard parts[1].count == 2, numbers[1] < 60 else { return nil }
            return Double(numbers[0] * 3600 + numbers[1] * 60 + numbers[2])
        }
        return Double(numbers[0] * 60 + numbers[1])
    }
}
