import Foundation

/// Runs long work, such as transcribing or summarising a meeting, at
/// background priority.
///
/// Why: a run started from a button inherits the interface's high
/// priority, and transcription then competed with the user's other apps
/// for the fast processor cores. At background priority macOS keeps it on
/// the efficiency cores and slows its disk reads, so the Mac stays usable;
/// the run takes longer, which is acceptable (decided 2026-12-09). The
/// user's ``ProcessingPace`` can move it to full speed while they are away.
public enum BackgroundWork {
    /// Runs `operation` in a detached task, on the efficiency cores until
    /// `fullSpeed` says otherwise.
    ///
    /// The pace is asked once before the work starts and then every
    /// `checkEvery`. Once it answers `true` the work is raised to
    /// `.userInitiated` and stays there until it ends: Swift can raise a
    /// running task's priority but never lower it again. The next run starts
    /// gentle again.
    ///
    /// The result comes back through a continuation, not by awaiting the
    /// task: Swift raises a task's priority to that of whoever awaits its
    /// value, which would undo the point.
    ///
    /// - Parameters:
    ///   - fullSpeed: Whether to work at full speed now. Never `true` keeps
    ///     the work at `.background` throughout.
    ///   - checkEvery: How often to ask `fullSpeed` while the work runs.
    ///   - operation: The work.
    /// - Returns: The work's result.
    /// - Throws: The work's error; `CancellationError` when the caller is
    ///   cancelled, because the cancellation is passed on to the work.
    public static func run<T: Sendable>(
        fullSpeed: @escaping @Sendable () async -> Bool = { false },
        checkEvery: Duration = .seconds(30),
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let fast = await fullSpeed()
        let handle = Handle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
                let work = Task.detached(priority: fast ? .userInitiated : .background) {
                    do { continuation.resume(returning: try await operation()) } catch {
                        continuation.resume(throwing: error)
                    }
                    handle.finish()
                }
                handle.start(work)
                guard !fast else { return }
                handle.watch(Task.detached(priority: .utility) {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: checkEvery)
                        if Task.isCancelled { return }
                        if await fullSpeed() {
                            work.escalatePriority(to: .userInitiated)
                            return
                        }
                    }
                })
            }
        } onCancel: {
            handle.cancel()
        }
    }

    /// The running task and its pace watcher, and whether the work was
    /// cancelled before it started or finished before the watcher began.
    private final class Handle: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?
        private var watcher: Task<Void, Never>?
        private var cancelled = false
        private var finished = false

        func start(_ t: Task<Void, Never>) {
            let cancelNow = lock.withLock { task = t; return cancelled }
            if cancelNow { t.cancel() }
        }

        func watch(_ w: Task<Void, Never>) {
            let stopNow = lock.withLock { watcher = w; return finished || cancelled }
            if stopNow { w.cancel() }
        }

        func finish() {
            let w = lock.withLock { finished = true; return watcher }
            w?.cancel()
        }

        func cancel() {
            let (t, w) = lock.withLock { cancelled = true; return (task, watcher) }
            t?.cancel()
            w?.cancel()
        }
    }
}
