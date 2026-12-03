import Foundation

/// Formats and parses the clock timestamps used in `transcript.md` and summaries.
///
/// Two shapes are produced: `mm:ss` below one hour (`"08:15"`) and `h:mm:ss`
/// from one hour on (`"1:02:03"`, hours unpadded). Fractions of a second are
/// truncated toward zero, so a timestamp never points later than the speech it
/// labels.
public enum TimeFormat {
    /// Formats a number of seconds as a clock string.
    ///
    /// - Parameters:
    ///   - seconds: Seconds since the start of the meeting. Fractions are
    ///     truncated toward zero; negative values keep a leading `-`.
    /// - Returns: `"mm:ss"` below one hour, `"h:mm:ss"` from one hour on, or
    ///   `"--:--"` when `seconds` is NaN or infinite (never a made-up time).
    ///
    /// ```swift
    /// TimeFormat.clock(495)   // "08:15"
    /// TimeFormat.clock(3723)  // "1:02:03"
    /// ```
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "--:--" }
        let whole = Int(seconds.magnitude.rounded(.down))
        let sign = (seconds < 0 && whole > 0) ? "-" : ""
        let h = whole / 3600
        let m = (whole % 3600) / 60
        let s = whole % 60
        if h > 0 {
            return sign + "\(h):" + pad2(m) + ":" + pad2(s)
        }
        return sign + pad2(m) + ":" + pad2(s)
    }

    /// Parses a clock string produced by ``clock(_:)``; the inverse of it.
    ///
    /// Accepts `m:ss`, `mm:ss` and `h:mm:ss` (any number of hour digits), an
    /// optional leading `-`, and surrounding whitespace. Seconds must be two
    /// digits below 60; with hours present, minutes must be two digits below 60.
    ///
    /// - Parameters:
    ///   - s: The string to parse.
    /// - Returns: The number of whole seconds, or `nil` when `s` is not a clock
    ///   string in one of the accepted shapes.
    public static func parse(_ s: String) -> Double? {
        var text = Substring(s.trimmingCharacters(in: .whitespacesAndNewlines))
        var negative = false
        if text.first == "-" {
            negative = true
            text = text.dropFirst()
        }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigitChar) })
        else { return nil }

        let secondsPart = parts[parts.count - 1]
        let minutesPart = parts[parts.count - 2]
        guard secondsPart.count == 2, let sec = Int(secondsPart), sec < 60 else { return nil }
        var total: Int
        if parts.count == 3 {
            guard minutesPart.count == 2, let min = Int(minutesPart), min < 60,
                  let hours = Int(parts[0]) else { return nil }
            total = hours * 3600 + min * 60 + sec
        } else {
            guard minutesPart.count <= 2, let min = Int(minutesPart), min < 60 else { return nil }
            total = min * 60 + sec
        }
        if negative { total = -total }
        return Double(total)
    }

    private static func pad2(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }
}

private extension Character {
    var isASCIIDigitChar: Bool { ("0"..."9").contains(self) }
}
