import Foundation
import Testing
@testable import MatuCore

/// Tests for the summariser's private clock-time text.
@Suite("SummaryTimestamp")
struct SummaryTimestampTests {
    @Test("formats under an hour as mm:ss, flooring fractions")
    func underAnHour() {
        #expect(SummaryTimestamp.format(0) == "00:00")
        #expect(SummaryTimestamp.format(59.9) == "00:59")
        #expect(SummaryTimestamp.format(754.2) == "12:34")
        #expect(SummaryTimestamp.format(3599.99) == "59:59")
    }

    @Test("formats an hour or more as h:mm:ss")
    func overAnHour() {
        #expect(SummaryTimestamp.format(3600) == "1:00:00")
        #expect(SummaryTimestamp.format(3725) == "1:02:05")
    }

    @Test("negative and non-finite times format as 00:00")
    func clamps() {
        #expect(SummaryTimestamp.format(-3) == "00:00")
        #expect(SummaryTimestamp.format(.nan) == "00:00")
    }

    @Test("parses mm:ss, m:ss and h:mm:ss")
    func parses() {
        #expect(SummaryTimestamp.parse("12:34") == 754)
        #expect(SummaryTimestamp.parse("2:05") == 125)
        #expect(SummaryTimestamp.parse("1:02:05") == 3725)
        #expect(SummaryTimestamp.parse(" 75:00 ") == 4500)
    }

    @Test("rejects malformed times")
    func rejects() {
        for s in ["", "12", "12:60", "1:60:00", "a:bc", "-1:00", "1:2:3:4", "12:3"] {
            #expect(SummaryTimestamp.parse(s) == nil, "\(s)")
        }
    }

    @Test("format then parse round-trips whole seconds")
    func roundTrip() {
        for t in [0, 1, 59, 60, 3599, 3600, 7322] {
            #expect(SummaryTimestamp.parse(SummaryTimestamp.format(Double(t))) == Double(t))
        }
    }
}
