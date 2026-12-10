import Foundation
import Testing
@testable import MatuCore

@Suite("Background work")
struct BackgroundWorkTests {
    @Test("Runs the work at background priority and returns its result")
    func runsAtBackgroundPriority() async throws {
        let seen = try await Task(priority: .userInitiated) {
            try await BackgroundWork.run { Task.currentPriority }
        }.value
        #expect(seen == .background)
    }

    @Test("Passes the work's error through")
    func passesErrors() async {
        struct Boom: Error {}
        await #expect(throws: Boom.self) {
            try await BackgroundWork.run { () async throws -> Int in throw Boom() }
        }
    }

    @Test("Guard: cancelling the caller cancels the work", .timeLimit(.minutes(1)))
    func cancellationReachesWork() async throws {
        let caller = Task {
            try await BackgroundWork.run { () async throws -> Bool in
                try await Task.sleep(for: .seconds(30))
                return true
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        caller.cancel()
        await #expect(throws: CancellationError.self) { _ = try await caller.value }
    }

    @Test("Starts at full speed when the pace already says so")
    func startsFast() async throws {
        let seen = try await BackgroundWork.run(fullSpeed: { true }) { Task.currentPriority }
        #expect(seen == .userInitiated)
    }

    @Test("Moves to full speed mid-run once the pace says so", .timeLimit(.minutes(1)))
    func speedsUp() async throws {
        let flag = Flag()
        let seen = try await BackgroundWork.run(fullSpeed: { flag.value }, checkEvery: .milliseconds(10)) {
            let before = Task.currentPriority
            flag.value = true
            while Task.currentPriority < .userInitiated { try await Task.sleep(for: .milliseconds(5)) }
            return [before, Task.currentPriority]
        }
        #expect(seen == [.background, .userInitiated])
    }

    @Test("Stays on the efficiency cores while the pace says gentle")
    func staysGentle() async throws {
        let seen = try await BackgroundWork.run(fullSpeed: { false }, checkEvery: .milliseconds(5)) {
            try await Task.sleep(for: .milliseconds(100))
            return Task.currentPriority
        }
        #expect(seen == .background)
    }

    @Test("Guard: the pace is no longer checked once the work is done")
    func checkingStops() async throws {
        let calls = Counter()
        _ = try await BackgroundWork.run(fullSpeed: { calls.increment(); return false },
                                         checkEvery: .milliseconds(5)) { 1 }
        try await Task.sleep(for: .milliseconds(30))
        let settled = calls.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(calls.value == settled)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool {
        get { lock.withLock { v } }
        set { lock.withLock { v = newValue } }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func increment() { lock.withLock { n += 1 } }
}
