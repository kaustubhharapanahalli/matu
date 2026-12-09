import Foundation

/// The gate between an audio source and the file it is written to.
///
/// Called from the audio thread for every buffer. It drops buffers while
/// paused or after `close()`, and on the first write error it records the
/// failure, reports it once, and refuses every later buffer: the recorder
/// must never look as if it is recording while nothing reaches the disk.
///
/// Generic over the buffer type so the logic is unit-tested without audio
/// hardware or `AVAudioPCMBuffer`.
final class TrackSink<Buffer>: @unchecked Sendable {
    private let lock = NSLock()
    private let write: (Buffer) throws -> Void
    private let onFailure: @Sendable (String) -> Void
    private var _isPaused = false
    private var _failure: String?
    private var _closed = false
    private var _buffersWritten = 0

    /// - Parameters:
    ///   - write: Writes one buffer; throws if the disk write failed.
    ///   - onFailure: Called once, with the error's description, on the first
    ///     write failure.
    init(write: @escaping (Buffer) throws -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        self.write = write
        self.onFailure = onFailure
    }

    /// While `true`, buffers are dropped.
    var isPaused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _isPaused }
        set { lock.lock(); _isPaused = newValue; lock.unlock() }
    }

    /// The first write failure, if any.
    var failure: String? { lock.lock(); defer { lock.unlock() }; return _failure }

    /// Number of buffers written successfully.
    var buffersWritten: Int { lock.lock(); defer { lock.unlock() }; return _buffersWritten }

    /// Writes `buffer` unless paused, closed or failed.
    /// - Parameters:
    ///   - buffer: The buffer.
    ///   - evenWhilePaused: Write it even while paused. For silence that
    ///     fills a gap recorded before the pause.
    /// - Returns: `true` if the buffer was written.
    @discardableResult
    func receive(_ buffer: Buffer, evenWhilePaused: Bool = false) -> Bool {
        lock.lock()
        guard !_isPaused || evenWhilePaused, !_closed, _failure == nil else {
            lock.unlock()
            return false
        }
        do {
            try write(buffer)
            _buffersWritten += 1
            lock.unlock()
            return true
        } catch {
            let message = String(describing: error)
            _failure = message
            lock.unlock()
            onFailure(message)
            return false
        }
    }

    /// Stops accepting buffers for good.
    func close() {
        lock.lock(); _closed = true; lock.unlock()
    }
}
