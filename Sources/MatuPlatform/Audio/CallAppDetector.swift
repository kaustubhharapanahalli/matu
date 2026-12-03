import AppKit
import Foundation

/// An app that may be carrying a call, as offered in the recorder's
/// "Record audio from" menu.
public struct CallApp: Hashable, Sendable, Codable {
    /// Whether the app is a dedicated call app or a web browser.
    public enum Kind: String, Hashable, Sendable, Codable {
        case callApp
        case browser
    }

    /// The app's bundle identifier, for example `us.zoom.xos`.
    public var bundleID: String
    /// Human-readable app name, for example "Zoom".
    public var name: String
    /// Whether this is a call app or a browser.
    public var kind: Kind

    /// What the menu shows. A browser is shown as "<name> — Browser (Meet?)":
    /// Google Meet runs in a browser, but a running browser is no evidence
    /// that a Meet call is in progress, so the label says so.
    public var label: String {
        switch kind {
        case .callApp: return name
        case .browser: return "\(name) — Browser (Meet?)"
        }
    }

    /// Creates a call app description.
    /// - Parameters:
    ///   - bundleID: The app's bundle identifier.
    ///   - name: Human-readable name.
    ///   - kind: Call app or browser.
    public init(bundleID: String, name: String, kind: Kind) {
        self.bundleID = bundleID
        self.name = name
        self.kind = kind
    }
}

/// Finds running apps that may be carrying a call.
///
/// The mapping from bundle identifiers is pure and unit-tested; only
/// `runningCallApps()` touches the system (`NSWorkspace`).
public struct CallAppDetector {
    /// Known apps, in the order the menu lists them. Call apps come before
    /// browsers.
    ///
    /// Bundle IDs confirmed on a development Mac (2026-11-30): Zoom, Teams
    /// (`teams2`), Slack, FaceTime, Chrome, Safari, Edge. The rest are
    /// unverified.
    public static let known: [CallApp] = [
        CallApp(bundleID: "us.zoom.xos", name: "Zoom", kind: .callApp),
        CallApp(bundleID: "com.microsoft.teams2", name: "Microsoft Teams", kind: .callApp),
        CallApp(bundleID: "com.microsoft.teams", name: "Microsoft Teams (classic)", kind: .callApp),
        CallApp(bundleID: "com.cisco.webexmeetingsapp", name: "Webex Meetings", kind: .callApp),
        CallApp(bundleID: "Cisco-Systems.Spark", name: "Webex", kind: .callApp),
        CallApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", kind: .callApp),
        CallApp(bundleID: "com.apple.FaceTime", name: "FaceTime", kind: .callApp),
        CallApp(bundleID: "com.google.Chrome", name: "Google Chrome", kind: .browser),
        CallApp(bundleID: "com.apple.Safari", name: "Safari", kind: .browser),
        CallApp(bundleID: "org.mozilla.firefox", name: "Firefox", kind: .browser),
        CallApp(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", kind: .browser),
        CallApp(bundleID: "company.thebrowser.Browser", name: "Arc", kind: .browser),
        CallApp(bundleID: "com.brave.Browser", name: "Brave", kind: .browser),
    ]

    /// The known call app with this bundle ID.
    /// - Parameters:
    ///   - id: A bundle identifier, matched exactly (case-sensitive).
    /// - Returns: The app, or `nil` if it is not a known call app or browser.
    public static func callApp(forBundleID id: String) -> CallApp? {
        known.first { $0.bundleID == id }
    }

    /// The known call apps among `ids`, in `known` order, without duplicates.
    /// - Parameters:
    ///   - ids: Bundle IDs of running apps, in any order.
    /// - Returns: Call apps first, then browsers; unknown IDs are dropped.
    public static func callApps(fromRunning ids: [String]) -> [CallApp] {
        let running = Set(ids)
        return known.filter { running.contains($0.bundleID) }
    }

    /// The call apps running now.
    /// - Returns: See `callApps(fromRunning:)`.
    public static func runningCallApps() -> [CallApp] {
        callApps(fromRunning: NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}
