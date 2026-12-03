import Foundation

/// Time strings shown by the app's screens: the recorder timer, meeting
/// lengths in the library, and how far away a calendar event is.
///
/// Pure: nothing here reads the clock or the Mac's locale.
public enum TimeDisplay {
    /// The recorder timer, `mm:ss` or `h:mm:ss`.
    ///
    /// - Parameter seconds: Recorded seconds. Negative values show as
    ///   `00:00` (a timer never runs backwards); NaN or infinity as `--:--`.
    /// - Returns: The timer text, for example `"23:41"`.
    public static func elapsed(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "--:--" }
        return TimeFormat.clock(max(0, seconds))
    }

    /// A meeting's length for the library, in whole minutes.
    ///
    /// - Parameter seconds: The duration.
    /// - Returns: `"48 min"` (rounded to the nearest minute), `"under 1 min"`
    ///   below 30 seconds' rounding, or `"length unknown"` for a negative,
    ///   NaN or infinite value (never a made-up length).
    public static func minutes(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "length unknown" }
        let m = Int((seconds / 60).rounded())
        return m < 1 ? "under 1 min" : "\(m) min"
    }

    /// How far an event's start is from now, for the recorder's calendar card.
    ///
    /// - Parameters:
    ///   - start: The event's start.
    ///   - now: The current time.
    /// - Returns: `"starts in 2 min"` (rounded up), `"starting now"` within
    ///   30 seconds either side, or `"started 5 min ago"` (rounded down).
    public static func relativeStart(_ start: Date, now: Date) -> String {
        let diff = start.timeIntervalSince(now)
        if abs(diff) <= 30 { return "starting now" }
        if diff > 0 { return "starts in \(Int((diff / 60).rounded(.up))) min" }
        return "started \(max(1, Int((-diff / 60).rounded(.down)))) min ago"
    }

    /// A clock time such as `14:00`, in a given time zone (24-hour clock).
    ///
    /// - Parameters:
    ///   - date: The moment.
    ///   - timeZone: The zone it is shown in.
    /// - Returns: `HH:mm`.
    public static func clockTime(_ date: Date, timeZone: TimeZone) -> String {
        let c = calendar(timeZone).dateComponents([.hour, .minute], from: date)
        return pad(c.hour ?? 0) + ":" + pad(c.minute ?? 0)
    }

    /// A full date and time for a meeting header, such as `30 Nov 2026, 14:00`.
    ///
    /// - Parameters:
    ///   - date: The moment.
    ///   - timeZone: The zone it is shown in.
    /// - Returns: `d MMM yyyy, HH:mm` with English month abbreviations.
    public static func dateTime(_ date: Date, timeZone: TimeZone) -> String {
        let c = calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        return "\(c.day ?? 0) \(monthNames[(c.month ?? 1) - 1]) \(c.year ?? 0), \(clockTime(date, timeZone: timeZone))"
    }

    static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let weekdayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    private static func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
