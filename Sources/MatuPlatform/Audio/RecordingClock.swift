import Foundation
import MatuCore

/// Time accounting for one recording: how many seconds have been recorded,
/// leaving out the time spent paused.
///
/// Pure value type. It reads the time only through the injected
/// `MatuCore.Clock`, so tests drive it with a hand-moved clock and the same
/// sequence of calls always gives the same numbers.
///
/// Calls that make no sense in the current state are no-ops rather than
/// errors: pausing twice, resuming while running, starting twice (the first
/// start time is kept) and anything after `stop()`. The recorder decides which
/// of those are user errors; this type only keeps the arithmetic right.
///
/// ```swift
/// var rc = RecordingClock(clock: SystemClock())
/// rc.start()
/// rc.pause()     // time stops counting
/// rc.resume()
/// let seconds = rc.stop()
/// ```
public struct RecordingClock: Sendable {
    /// Where the recording is.
    public enum State: Equatable, Sendable {
        case idle
        case running
        case paused
        case stopped
    }

    /// The current state.
    public private(set) var state: State = .idle

    private let clock: any MatuCore.Clock
    /// Seconds counted in finished running stretches.
    private var accumulated: Double = 0
    /// Start of the current running stretch, when running.
    private var runningSince: Date?

    /// Creates an idle clock.
    /// - Parameters:
    ///   - clock: Source of the current time.
    public init(clock: any MatuCore.Clock) {
        self.clock = clock
    }

    /// Starts counting. No-op unless idle.
    public mutating func start() {
        guard state == .idle else { return }
        state = .running
        runningSince = clock.now()
    }

    /// Stops counting until `resume()`. No-op unless running.
    public mutating func pause() {
        guard state == .running else { return }
        accumulated += currentStretch()
        runningSince = nil
        state = .paused
    }

    /// Continues counting after a pause. No-op unless paused.
    public mutating func resume() {
        guard state == .paused else { return }
        runningSince = clock.now()
        state = .running
    }

    /// Stops for good and returns the recorded time.
    ///
    /// Stopping while paused counts up to the pause. Calling it again returns
    /// the same value.
    /// - Returns: Seconds recorded, excluding pauses.
    @discardableResult
    public mutating func stop() -> Double {
        switch state {
        case .idle:
            state = .stopped
        case .running:
            accumulated += currentStretch()
            runningSince = nil
            state = .stopped
        case .paused, .stopped:
            state = .stopped
        }
        return accumulated
    }

    /// Seconds recorded so far, excluding pauses. Never negative, even if the
    /// clock moves backwards.
    public var elapsed: Double {
        accumulated + (state == .running ? currentStretch() : 0)
    }

    private func currentStretch() -> Double {
        guard let since = runningSince else { return 0 }
        return max(0, clock.now().timeIntervalSince(since))
    }
}
