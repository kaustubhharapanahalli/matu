import Foundation
import Testing
@testable import MatuPlatform

/// Tests for "a call started" in the Audio capture block: asking to record
/// when a call starts.
@Suite("CallStart: asking to record when a call starts")
struct CallStartTests {
    static let zoom = CallAppDetector.callApp(forBundleID: "us.zoom.xos")!
    static let chrome = CallAppDetector.callApp(forBundleID: "com.google.Chrome")!
    static let t0 = Date(timeIntervalSince1970: 1_000_000)

    func decide(_ now: [String], before: [String] = [], idle: Bool = true, enabled: Bool = true,
                at time: Date = t0, asked: [String: Date] = [:]) -> CallApp? {
        CallStart.appToAskAbout(micUsers: now, previousMicUsers: before, recorderIdle: idle,
                                enabled: enabled, now: time, lastAsked: asked)
    }

    @Test func aCallAppStartingTheMicrophoneIsAskedAbout() {
        #expect(decide(["us.zoom.xos"]) == Self.zoom)
    }

    @Test("A browser's helper process counts as the browser")
    func helperProcessesMapToTheirApp() {
        #expect(CallStart.callApp(forProcess: "com.google.Chrome.helper") == Self.chrome)
        #expect(CallStart.callApp(forProcess: "com.google.Chrome.helper.Renderer") == Self.chrome)
        #expect(CallStart.callApp(forProcess: "com.google.Chrome") == Self.chrome)
        #expect(decide(["com.google.Chrome.helper"]) == Self.chrome)
    }

    @Test("Other apps using the microphone are not asked about")
    func otherAppsAreIgnored() {
        #expect(CallStart.callApp(forProcess: "com.apple.CoreSpeech") == nil)
        #expect(CallStart.callApp(forProcess: "com.google.Chromebook") == nil)
        #expect(CallStart.callApp(forProcess: "") == nil)
        #expect(decide(["com.apple.CoreSpeech", "app.matu.Matu"]) == nil)
    }

    @Test("Only a start counts: an app already using the microphone is not asked about again")
    func onlyANewStartIsAskedAbout() {
        #expect(decide(["us.zoom.xos"], before: ["us.zoom.xos"]) == nil)
        #expect(decide(["us.zoom.xos", "com.google.Chrome.helper"], before: ["us.zoom.xos"]) == Self.chrome)
    }

    @Test("A dedicated call app wins over a browser that starts at the same time")
    func callAppsComeFirst() {
        #expect(decide(["com.google.Chrome.helper", "us.zoom.xos"]) == Self.zoom)
    }

    @Test("Guard: nothing is asked while Matu is recording or busy")
    func guardNotIdle() {
        #expect(decide(["us.zoom.xos"], idle: false) == nil)
    }

    @Test("Guard: nothing is asked when the setting is off")
    func guardDisabled() {
        #expect(decide(["us.zoom.xos"], enabled: false) == nil)
    }

    @Test("Guard: an app asked about in the last ten minutes is not asked about again")
    func guardCooldown() {
        let asked = ["us.zoom.xos": Self.t0]
        #expect(decide(["us.zoom.xos"], at: Self.t0.addingTimeInterval(9 * 60), asked: asked) == nil)
        #expect(decide(["us.zoom.xos"], at: Self.t0.addingTimeInterval(10 * 60), asked: asked) == Self.zoom)
        #expect(decide(["com.google.Chrome.helper"], at: Self.t0.addingTimeInterval(60), asked: asked) == Self.chrome)
    }

    @Test func determinism() {
        let users = ["com.google.Chrome.helper", "us.zoom.xos", "com.apple.CoreSpeech"]
        #expect(decide(users) == decide(users.reversed()))
        #expect(decide(users) == decide(users))
    }

    @Test("Functional: the microphone users can be read from the system")
    func readsTheSystem() {
        // Nothing may be using the microphone now; the call must still succeed
        // and never list an empty bundle ID.
        #expect(!CallStart.microphoneUsers().contains(""))
    }
}
