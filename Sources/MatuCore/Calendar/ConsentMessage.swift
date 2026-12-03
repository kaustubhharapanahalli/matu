import Foundation

/// A short message the user can paste into a call's chat to tell the other
/// people that the call is being recorded.
///
/// Templates may contain two placeholders:
///
/// - `{names}` — the attendees, joined naturally: "everyone" for none, "Sam",
///   "Sam and Priya", "Sam, Priya and Lee".
/// - `{app}` — the app's name.
///
/// Rendering is pure: the same template and names always give the same text.
public enum ConsentMessage {
    /// The built-in message. Contains `{names}` and `{app}`.
    public static let defaultText =
        "Hi {names}, I'm recording this call with {app} to take notes. "
        + "The audio and transcript stay on my laptop and are not uploaded anywhere. "
        + "Let me know if you'd rather I didn't record."

    /// The word used for `{names}` when no attendee names are known.
    public static let noNamesText = "everyone"

    /// Fills a consent-message template.
    ///
    /// Names are trimmed; empty names and repeats are dropped, keeping the
    /// first occurrence's position. A template without placeholders is
    /// returned unchanged.
    ///
    /// - Parameters:
    ///   - template: Message text, usually `defaultText` or the user's own
    ///     version from Settings.
    ///   - attendees: Display names of the other people on the call.
    ///   - appName: Replaces `{app}`.
    /// - Returns: The message, ready to paste.
    ///
    /// ```swift
    /// ConsentMessage.render("Hi {names}!", attendees: ["Sam", "Priya", "Lee"])
    /// // "Hi Sam, Priya and Lee!"
    /// ```
    public static func render(_ template: String, attendees: [String], appName: String = "Matu") -> String {
        template
            .replacingOccurrences(of: "{names}", with: joinNames(attendees))
            .replacingOccurrences(of: "{app}", with: appName)
    }

    /// Joins names as "A", "A and B", "A, B and C"; "everyone" when empty.
    ///
    /// - Parameter names: Display names; trimmed, with empties and repeats dropped.
    /// - Returns: The joined names.
    public static func joinNames(_ names: [String]) -> String {
        let clean = cleanNames(names)
        switch clean.count {
        case 0: return noNamesText
        case 1: return clean[0]
        default: return clean.dropLast().joined(separator: ", ") + " and " + clean[clean.count - 1]
        }
    }

    /// Trims names and drops empty ones and repeats, keeping first-seen order.
    static func cleanNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for name in names {
            let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, seen.insert(t).inserted { out.append(t) }
        }
        return out
    }
}
