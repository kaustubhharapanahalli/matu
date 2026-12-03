import Foundation
import Testing
@testable import MatuCore

/// Tests for `TimeFormat`.
@Suite("TimeFormat")
struct TimeFormatTests {
    @Test("Under an hour formats as mm:ss, zero-padded")
    func underAnHour() {
        #expect(TimeFormat.clock(0) == "00:00")
        #expect(TimeFormat.clock(5) == "00:05")
        #expect(TimeFormat.clock(495) == "08:15")
        #expect(TimeFormat.clock(3599) == "59:59")
    }

    @Test("From one hour formats as h:mm:ss, hours unpadded")
    func pastAnHour() {
        #expect(TimeFormat.clock(3600) == "1:00:00")
        #expect(TimeFormat.clock(3723) == "1:02:03")
        #expect(TimeFormat.clock(36_000) == "10:00:00")
    }

    @Test("Fractions are floored, never rounded up past the speech")
    func floorsFractions() {
        #expect(TimeFormat.clock(8.99) == "00:08")
        #expect(TimeFormat.clock(3599.999) == "59:59")
    }

    @Test("Negative times keep their sign; non-finite times render as --:--")
    func negativeAndNonFinite() {
        #expect(TimeFormat.clock(-5) == "-00:05")
        #expect(TimeFormat.clock(.nan) == "--:--")
        #expect(TimeFormat.clock(.infinity) == "--:--")
    }

    @Test("parse reads both shapes")
    func parsesBothShapes() {
        #expect(TimeFormat.parse("08:15") == 495)
        #expect(TimeFormat.parse("8:15") == 495)
        #expect(TimeFormat.parse("1:02:03") == 3723)
        #expect(TimeFormat.parse(" 00:05 ") == 5)
        #expect(TimeFormat.parse("-00:05") == -5)
    }

    @Test("parse rejects malformed strings", arguments: [
        "", "abc", "5", "1:2", "00:60", "1:60:00", "1:00:60", "1:2:3:4", "--:--", "08:15x", "+08:15", "08:-1",
    ])
    func parseRejects(_ s: String) {
        #expect(TimeFormat.parse(s) == nil, "parsed \(s)")
    }

    @Test("parse(clock(x)) == floor(x) for a sweep of times")
    func roundTripFromSeconds() {
        let samples: [Double] = [0, 0.5, 1, 59, 60, 61.7, 599, 3599.2, 3600, 3661, 7322.9, 86_399, 360_000]
        for x in samples {
            #expect(TimeFormat.parse(TimeFormat.clock(x)) == x.rounded(.down), "x = \(x)")
            #expect(TimeFormat.parse(TimeFormat.clock(-x)) == -(x.rounded(.down)), "x = -\(x)")
        }
    }

    @Test("clock(parse(s)) == s for canonical strings")
    func roundTripFromString() {
        for s in ["00:00", "00:59", "08:15", "59:59", "1:00:00", "1:02:03", "12:34:56"] {
            #expect(TimeFormat.parse(s).map(TimeFormat.clock) == s, "s = \(s)")
        }
    }
}
