import Foundation
import Testing
@testable import MatuPlatform

/// Tests for call-app detection in the Audio capture block.
@Suite("CallAppDetector")
struct CallAppDetectorTests {
    @Test("Known call apps map to their names", arguments: [
        ("us.zoom.xos", "Zoom"),
        ("com.microsoft.teams2", "Microsoft Teams"),
        ("com.microsoft.teams", "Microsoft Teams (classic)"),
        ("com.cisco.webexmeetingsapp", "Webex Meetings"),
        ("Cisco-Systems.Spark", "Webex"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.apple.FaceTime", "FaceTime"),
    ])
    func callApps(id: String, name: String) {
        let app = CallAppDetector.callApp(forBundleID: id)
        #expect(app == CallApp(bundleID: id, name: name, kind: .callApp))
        #expect(app?.label == name)
    }

    @Test("Browsers are labelled as a possible Meet call, not as Meet", arguments: [
        "com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "com.brave.Browser",
    ])
    func browsers(id: String) throws {
        let app = try #require(CallAppDetector.callApp(forBundleID: id))
        #expect(app.kind == .browser)
        #expect(app.label.hasSuffix("Browser (Meet?)"))
        #expect(app.label.hasPrefix(app.name))
    }

    @Test("Unknown bundle IDs are not call apps")
    func unknown() {
        #expect(CallAppDetector.callApp(forBundleID: "com.apple.TextEdit") == nil)
        #expect(CallAppDetector.callApp(forBundleID: "") == nil)
    }

    @Test("Bundle IDs are matched exactly (case matters on macOS)")
    func caseSensitive() {
        #expect(CallAppDetector.callApp(forBundleID: "US.ZOOM.XOS") == nil)
    }

    @Test("Running list: call apps first, then browsers, no duplicates, unknowns dropped")
    func runningList() {
        let running = ["com.google.Chrome", "com.apple.TextEdit", "us.zoom.xos",
                       "com.google.Chrome", "com.apple.FaceTime"]
        let ids = CallAppDetector.callApps(fromRunning: running).map(\.bundleID)
        #expect(ids == ["us.zoom.xos", "com.apple.FaceTime", "com.google.Chrome"])
    }

    @Test("Running list order does not depend on launch order (determinism)")
    func orderIndependent() {
        let a = ["com.apple.FaceTime", "us.zoom.xos", "com.apple.Safari"]
        #expect(CallAppDetector.callApps(fromRunning: a)
                == CallAppDetector.callApps(fromRunning: a.reversed()))
    }

    @Test("Nothing running gives an empty list")
    func emptyList() { #expect(CallAppDetector.callApps(fromRunning: []).isEmpty) }
}
