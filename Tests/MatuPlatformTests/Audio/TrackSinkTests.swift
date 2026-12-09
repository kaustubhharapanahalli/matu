import Foundation
import Testing
@testable import MatuPlatform

private struct DiskFull: Error, CustomStringConvertible {
    var description: String { "disk full" }
}

/// Collects what a sink wrote and what it reported. Thread-safe.
private final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var _written: [Int] = []
    private var _failures: [String] = []
    var failAfter: Int? = nil

    var written: [Int] { lock.lock(); defer { lock.unlock() }; return _written }
    var failures: [String] { lock.lock(); defer { lock.unlock() }; return _failures }

    func write(_ x: Int) throws {
        lock.lock(); defer { lock.unlock() }
        if let n = failAfter, _written.count >= n { throw DiskFull() }
        _written.append(x)
    }

    func failed(_ message: String) {
        lock.lock(); defer { lock.unlock() }
        _failures.append(message)
    }

    func sink() -> TrackSink<Int> {
        TrackSink(write: { try self.write($0) }, onFailure: { self.failed($0) })
    }
}

/// Tests for the write gate of the Audio capture block.
@Suite("TrackSink")
struct TrackSinkTests {
    @Test("Buffers are written in order while not paused")
    func writes() {
        let p = Probe()
        let s = p.sink()
        #expect(s.receive(1))
        #expect(s.receive(2))
        #expect(p.written == [1, 2])
        #expect(s.buffersWritten == 2)
    }

    @Test("Buffers received while paused are dropped, not written")
    func pausedDrops() {
        let p = Probe()
        let s = p.sink()
        s.receive(1)
        s.isPaused = true
        #expect(!s.receive(2))
        s.isPaused = false
        s.receive(3)
        #expect(p.written == [1, 3])
    }

    @Test("Guard: a write failure is reported once and nothing more is written")
    func writeFailure() {
        let p = Probe()
        p.failAfter = 1
        let s = p.sink()
        #expect(s.receive(1))
        #expect(!s.receive(2))
        #expect(!s.receive(3))
        #expect(p.written == [1])
        #expect(p.failures == ["disk full"])
        #expect(s.failure == "disk full")
    }

    @Test("After close, buffers are dropped")
    func closed() {
        let p = Probe()
        let s = p.sink()
        s.close()
        #expect(!s.receive(1))
        #expect(p.written.isEmpty)
        #expect(p.failures.isEmpty)
    }

    @Test("Silence padding is written while paused, but never after close")
    func writeWhilePaused() {
        let p = Probe()
        let s = p.sink()
        s.isPaused = true
        #expect(!s.receive(1))
        #expect(s.receive(2, evenWhilePaused: true))
        s.close()
        #expect(!s.receive(3, evenWhilePaused: true))
        #expect(p.written == [2])
    }
}
