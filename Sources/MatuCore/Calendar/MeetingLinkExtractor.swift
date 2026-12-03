import Foundation

/// Finds the conferencing link (Zoom, Google Meet, Microsoft Teams) for a
/// calendar event from the fields a calendar app stores.
///
/// Pure and deterministic: the same strings always give the same URL. The
/// calendar adapter calls it with an event's URL field, location and notes.
///
/// Only links to a recognised service *and* a joinable path count. A calendar
/// event's URL field often holds something else (a document, an agenda), and
/// treating that as a call link would make the event look like an online call.
public enum MeetingLinkExtractor {
    /// Returns the event's conferencing link, or `nil` if it has none.
    ///
    /// Looks, in order, at `eventURL`, then `location`, then `notes`, and returns
    /// the first recognised meeting link found. Within one text, the earliest
    /// link wins. Trailing punctuation (`.`, `,`, `)`, `>` …) is not part of the
    /// link.
    ///
    /// - Parameters:
    ///   - eventURL: The event's URL field, if any.
    ///   - location: The event's location text, if any.
    ///   - notes: The event's notes (description) text, if any.
    /// - Returns: The first Zoom, Meet or Teams join link, or `nil`.
    ///
    /// ```swift
    /// MeetingLinkExtractor.meetingURL(
    ///     eventURL: nil, location: "Room 4 / https://meet.google.com/abc-defg-hij", notes: nil)
    /// // https://meet.google.com/abc-defg-hij
    /// ```
    public static func meetingURL(eventURL: URL?, location: String?, notes: String?) -> URL? {
        if let eventURL, isMeetingLink(eventURL) { return eventURL }
        for text in [location, notes] {
            if let text, let url = firstMeetingLink(in: text) { return url }
        }
        return nil
    }

    /// Returns the earliest recognised meeting link in `text`, or `nil`.
    ///
    /// - Parameter text: Free text, such as event notes.
    /// - Returns: The first Zoom, Meet or Teams join link in the text.
    public static func firstMeetingLink(in text: String) -> URL? {
        for candidate in urlCandidates(in: text) {
            if let url = URL(string: candidate), isMeetingLink(url) { return url }
        }
        return nil
    }

    /// Whether `url` is a join link for a recognised conferencing service.
    ///
    /// Recognised: Zoom (`zoom.us`, `zoomgov.com` and their subdomains, paths
    /// `/j/`, `/my/`, `/s/`, `/w/`, `/wc/`), Google Meet (`meet.google.com`
    /// with a meeting code), Microsoft Teams (`teams.microsoft.com` or
    /// `teams.live.com`, paths `/l/meetup-join/` or `/meet/`). Only `http` and
    /// `https` links count. Hosts are matched exactly or as a subdomain, so
    /// `zoom.us.example.com` is not Zoom.
    ///
    /// - Parameter url: The link to classify.
    /// - Returns: `true` for a recognised join link.
    public static func isMeetingLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

        if on("zoom.us") || on("zoomgov.com") {
            return ["/j/", "/my/", "/s/", "/w/", "/wc/"].contains { path.hasPrefix($0) }
        }
        if host == "meet.google.com" {
            let code = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return !code.isEmpty
        }
        if on("teams.microsoft.com") || on("teams.live.com") {
            return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/")
        }
        return false
    }

    /// Substrings of `text` that look like `http(s)://…` links, in order.
    private static func urlCandidates(in text: String) -> [String] {
        // Links end at whitespace or at characters that commonly wrap them in
        // notes (`<…>` in Outlook, quotes in HTML-ish text).
        let pattern = #"https?://[^\s<>"']+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        let trailing = CharacterSet(charactersIn: ".,;:!?)]}*")
        return regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            var s = String(text[r])
            while let last = s.unicodeScalars.last, trailing.contains(last) {
                s.unicodeScalars.removeLast()
            }
            return s
        }
    }
}
