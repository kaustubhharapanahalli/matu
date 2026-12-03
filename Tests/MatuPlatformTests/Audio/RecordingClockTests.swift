import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Tests for the time accounting of the Audio capture block.
@Suite("RecordingClock")
struct RecordingClockTests {
    @Test("Before start, elapsed is zero and the state is idle")
    func idle() {
        let clock = ManualClock()
        let rc = RecordingClock(clock: clock)
        clock.advance(5)
        #expect(rc.state == .idle)
        #expect(rc.elapsed == 0)
    }

    @Test("While running, elapsed follows the clock")
    func running() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(12.5)
        #expect(rc.state == .running)
        #expect(rc.elapsed == 12.5)
    }

    @Test("Paused time is not counted")
    func pauseExcluded() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(10)
        rc.pause()
        clock.advance(100)
        #expect(rc.state == .paused)
        #expect(rc.elapsed == 10)
        rc.resume()
        clock.advance(5)
        #expect(rc.elapsed == 15)
    }

    @Test("Two pauses are both excluded")
    func pauseTwice() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(10); rc.pause()
        clock.advance(30); rc.resume()
        clock.advance(20); rc.pause()
        clock.advance(40); rc.resume()
        clock.advance(1)
        #expect(rc.elapsed == 31)
    }

    @Test("Pausing twice in a row is a no-op")
    func doublePause() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(10); rc.pause()
        clock.advance(5); rc.pause()
        clock.advance(5); rc.resume()
        clock.advance(1)
        #expect(rc.elapsed == 11)
    }

    @Test("Resume without pause, and pause before start, are no-ops")
    func strayCalls() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.pause()
        rc.resume()
        #expect(rc.state == .idle)
        rc.start()
        clock.advance(3)
        rc.resume()
        #expect(rc.state == .running)
        #expect(rc.elapsed == 3)
    }

    @Test("Stopping while paused returns the time up to the pause")
    func stopWhilePaused() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(8); rc.pause()
        clock.advance(60)
        #expect(rc.stop() == 8)
        #expect(rc.state == .stopped)
    }

    @Test("After stop, elapsed is frozen and further calls change nothing")
    func frozenAfterStop() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(4)
        #expect(rc.stop() == 4)
        clock.advance(10)
        rc.resume(); rc.pause(); rc.start()
        #expect(rc.state == .stopped)
        #expect(rc.elapsed == 4)
        #expect(rc.stop() == 4)
    }

    @Test("Starting twice does not reset the start time")
    func doubleStart() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(6)
        rc.start()
        clock.advance(1)
        #expect(rc.elapsed == 7)
    }

    @Test("A clock that jumps backwards never gives negative time")
    func clockJumpsBack() {
        let clock = ManualClock()
        var rc = RecordingClock(clock: clock)
        rc.start()
        clock.advance(-30)
        #expect(rc.elapsed == 0)
        clock.advance(40)
        #expect(rc.elapsed == 10)
    }

    @Test("Same sequence of calls and times gives the same elapsed (determinism)")
    func deterministic() {
        func run() -> [Double] {
            let clock = ManualClock()
            var rc = RecordingClock(clock: clock)
            var out: [Double] = []
            rc.start(); clock.advance(1.25); out.append(rc.elapsed)
            rc.pause(); clock.advance(7); out.append(rc.elapsed)
            rc.resume(); clock.advance(0.5); out.append(rc.stop())
            return out
        }
        #expect(run() == run())
        #expect(run() == [1.25, 1.25, 1.75])
    }
}
