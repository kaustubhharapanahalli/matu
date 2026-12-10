import Foundation
import Testing
@testable import MatuCore

@Suite("Summary schedule")
struct SummaryScheduleTests {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// 2026-12-09 at hh:mm UTC.
    static func at(_ h: Int, _ m: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: h, minute: m))!
    }

    static let gb: UInt64 = 1 << 30

    static func conditions(_ now: Date, idle: TimeInterval = 0, available: UInt64? = nil,
                           needed: UInt64? = nil) -> SystemConditions {
        SystemConditions(now: now, idleSeconds: idle, availableMemory: available, neededMemory: needed)
    }

    func decide(_ s: SummarySchedule, _ c: SystemConditions) -> SummaryDecision {
        s.decision(c, calendar: Self.calendar)
    }

    @Test("Right away: summarises at once, at any time")
    func rightAway() {
        var s = SummarySchedule(); s.waitForMemory = false
        #expect(s.when == .rightAway)
        #expect(decide(s, Self.conditions(Self.at(3))) == .go)
    }

    @Test("When idle: waits until the Mac has been idle for the set minutes")
    func whenIdle() {
        var s = SummarySchedule(); s.when = .whenIdle; s.idleMinutes = 5; s.waitForMemory = false
        #expect(decide(s, Self.conditions(Self.at(10), idle: 299))
                == .wait("Waiting until the Mac has been idle for 5 minutes"))
        #expect(decide(s, Self.conditions(Self.at(10), idle: 300)) == .go)
    }

    @Test("After a time: waits until that time, then summarises until midnight")
    func afterTime() {
        var s = SummarySchedule(); s.when = .afterTime; s.startMinute = 18 * 60; s.waitForMemory = false
        #expect(decide(s, Self.conditions(Self.at(17, 59))) == .wait("Waiting until 18:00"))
        #expect(decide(s, Self.conditions(Self.at(18))) == .go)
        #expect(decide(s, Self.conditions(Self.at(23, 59))) == .go)
        #expect(decide(s, Self.conditions(Self.at(0, 30))) == .wait("Waiting until 18:00"))
    }

    @Test("Between two times: only inside the window, including one that crosses midnight")
    func between() {
        var s = SummarySchedule(); s.when = .betweenTimes; s.waitForMemory = false
        s.startMinute = 12 * 60; s.endMinute = 14 * 60 + 30
        #expect(decide(s, Self.conditions(Self.at(11, 59))) == .wait("Waiting until 12:00"))
        #expect(decide(s, Self.conditions(Self.at(12))) == .go)
        #expect(decide(s, Self.conditions(Self.at(14, 29))) == .go)
        #expect(decide(s, Self.conditions(Self.at(14, 30))) == .wait("Waiting until 12:00"))

        s.startMinute = 22 * 60; s.endMinute = 6 * 60
        #expect(decide(s, Self.conditions(Self.at(23))) == .go)
        #expect(decide(s, Self.conditions(Self.at(5, 59))) == .go)
        #expect(decide(s, Self.conditions(Self.at(6))) == .wait("Waiting until 22:00"))
        #expect(decide(s, Self.conditions(Self.at(21, 59))) == .wait("Waiting until 22:00"))
    }

    @Test("Between two equal times means any time")
    func equalTimes() {
        var s = SummarySchedule(); s.when = .betweenTimes; s.waitForMemory = false
        s.startMinute = 9 * 60; s.endMinute = 9 * 60
        #expect(decide(s, Self.conditions(Self.at(3))) == .go)
    }

    @Test("Memory: waits while the model would not fit in free memory, and says how much is needed")
    func memory() {
        let s = SummarySchedule()
        #expect(s.waitForMemory)
        #expect(decide(s, Self.conditions(Self.at(10), available: 9 * Self.gb, needed: 17 * Self.gb + Self.gb / 2))
                == .wait("Waiting for free memory: the model needs 17.5 GB, 9.0 GB is free"))
        #expect(decide(s, Self.conditions(Self.at(10), available: 18 * Self.gb, needed: 17 * Self.gb)) == .go)
    }

    @Test("Memory: an unknown need or unknown free memory never blocks")
    func memoryUnknown() {
        let s = SummarySchedule()
        #expect(decide(s, Self.conditions(Self.at(10), available: nil, needed: 17 * Self.gb)) == .go)
        #expect(decide(s, Self.conditions(Self.at(10), available: 1 * Self.gb, needed: nil)) == .go)
    }

    @Test("Memory check off: summarises even when memory is short")
    func memoryOff() {
        var s = SummarySchedule(); s.waitForMemory = false
        #expect(decide(s, Self.conditions(Self.at(10), available: 1 * Self.gb, needed: 17 * Self.gb)) == .go)
    }

    @Test("The time rule is checked before memory, so the reason names the time first")
    func timeBeforeMemory() {
        var s = SummarySchedule(); s.when = .afterTime; s.startMinute = 18 * 60
        #expect(decide(s, Self.conditions(Self.at(9), available: 1 * Self.gb, needed: 17 * Self.gb))
                == .wait("Waiting until 18:00"))
    }

    @Test("Decoding: missing keys take defaults; an out-of-range time is an error")
    func decoding() throws {
        let empty = try JSONDecoder().decode(SummarySchedule.self, from: Data("{}".utf8))
        #expect(empty == SummarySchedule())
        let partial = try JSONDecoder().decode(SummarySchedule.self,
                                               from: Data(#"{"when":"afterTime","startMinute":1200}"#.utf8))
        #expect(partial.when == .afterTime && partial.startMinute == 1200 && partial.idleMinutes == 5)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SummarySchedule.self, from: Data(#"{"startMinute":1440}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SummarySchedule.self, from: Data(#"{"idleMinutes":0}"#.utf8))
        }
    }

    @Test("Each choice has a distinct label for Settings")
    func labels() {
        let labels = SummarySchedule.When.allCases.map(\.label)
        #expect(labels == ["Right after transcription", "When the Mac is idle", "After a set time",
                           "Between two times"])
    }

    @Test("Determinism: the same conditions always give the same decision")
    func deterministic() {
        var s = SummarySchedule(); s.when = .betweenTimes; s.startMinute = 600; s.endMinute = 660
        let c = Self.conditions(Self.at(9), available: 2 * Self.gb, needed: 8 * Self.gb)
        #expect(Set((0..<20).map { _ in "\(decide(s, c))" }).count == 1)
    }
}
