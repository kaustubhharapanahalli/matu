import AVFAudio
import Foundation
import MatuCore

/// Records the microphone to `mic.caf` and, in call mode, the call's system
/// audio to `system.caf`, in the meeting folder. Implements `AudioCapturing`.
///
/// - Permissions are checked before anything is created on disk. Call mode
///   needs both the microphone and "Screen & System Audio Recording"; if
///   either is missing, `start` throws `CaptureError.permissionDenied` and
///   nothing is recorded. Call mode never falls back to mic only.
/// - Pausing keeps the inputs running but drops their buffers, so the files
///   contain only recorded audio and their time line equals `elapsed`.
/// - When the microphone changes (AirPods connect, a headset is unplugged),
///   the microphone reopens on the new device and the recording goes on. The
///   seconds without microphone audio are written as silence, so `mic.caf`
///   stays in step with `system.caf` and with the notes' times.
/// - If a file write fails, or a source stops by itself and cannot recover
///   (system-audio stream stopped, no microphone left), the recording stops at once,
///   `onFailure` is called, and `resume`/`stop` throw
///   `CaptureError.writeFailed`. What was written before the failure is kept.
///
/// ```swift
/// let recorder = MeetingRecorder()
/// recorder.callApp = CallAppDetector.runningCallApps().first
/// try await recorder.start(mode: .call, folder: meetingFolder)
/// ...
/// let result = try await recorder.stop()   // result.micFile, result.systemFile
/// ```
public final class MeetingRecorder: AudioCapturing, @unchecked Sendable {
    /// The microphone track's file name inside the meeting folder.
    public static let micFileName = "mic.caf"
    /// The system-audio track's file name inside the meeting folder.
    public static let systemFileName = "system.caf"

    private final class Track {
        let name: String
        let source: any AudioSource
        let format: AVAudioFormat
        let writer: any AudioTrackWriter
        let sink: TrackSink<AVAudioPCMBuffer>
        /// Frames written to the file so far. Guarded by the recorder's lock.
        var framesWritten: AVAudioFramePosition = 0
        init(name: String, source: any AudioSource, format: AVAudioFormat,
             writer: any AudioTrackWriter, sink: TrackSink<AVAudioPCMBuffer>) {
            self.name = name
            self.source = source
            self.format = format
            self.writer = writer
            self.sink = sink
        }
    }

    private final class Session {
        let mode: CaptureMode
        let folder: URL
        var mic: Track?
        var system: Track?
        var clock: RecordingClock
        var micLevel: Float = 0
        var systemLevel: Float = 0
        var failure: CaptureError?
        init(mode: CaptureMode, folder: URL, clock: RecordingClock) {
            self.mode = mode
            self.folder = folder
            self.clock = clock
        }
        var tracks: [Track] { [mic, system].compactMap { $0 } }
    }

    private enum Phase {
        case idle
        case starting
        case active(Session)
    }

    /// Restricts call-mode system audio to one app. `nil` captures all system
    /// audio except this app's own. Read when `start` is called.
    public var callApp: CallApp? {
        get { lock.lock(); defer { lock.unlock() }; return _callApp }
        set { lock.lock(); _callApp = newValue; lock.unlock() }
    }

    /// Called once, from a background thread, when a recording stops because
    /// of a failure. The error is always `CaptureError.writeFailed`.
    public var onFailure: (@Sendable (CaptureError) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _onFailure }
        set { lock.lock(); _onFailure = newValue; lock.unlock() }
    }

    private let lock = NSLock()
    private var phase: Phase = .idle
    private var _callApp: CallApp?
    private var _onFailure: (@Sendable (CaptureError) -> Void)?
    private let permissions: any CapturePermissionChecking
    private let makeMic: () -> any AudioSource
    private let makeSystem: (CallApp?) -> any AudioSource
    private let makeWriter: (URL, AVAudioFormat) throws -> any AudioTrackWriter
    private let clock: any MatuCore.Clock

    /// The permissions a mode needs, in the order they are checked.
    /// - Parameters:
    ///   - mode: The capture mode.
    /// - Returns: `[.microphone, .systemAudio]` for a call, `[.microphone]`
    ///   in person.
    /// - Throws: `RecorderError.notALiveMode` for `.imported`.
    public static func requiredPermissions(for mode: CaptureMode) throws -> [CapturePermission] {
        switch mode {
        case .call: return [.microphone, .systemAudio]
        case .inPerson: return [.microphone]
        case .imported: throw RecorderError.notALiveMode(mode)
        }
    }

    /// A recorder using the real microphone, ScreenCaptureKit and system time.
    public convenience init() {
        self.init(permissions: SystemPermissions(),
                  makeMic: { MicSource() },
                  makeSystem: { SystemAudioSource(callApp: $0) },
                  makeWriter: { try CAFTrackWriter(url: $0, format: $1) },
                  clock: SystemClock())
    }

    init(permissions: any CapturePermissionChecking,
         makeMic: @escaping () -> any AudioSource,
         makeSystem: @escaping (CallApp?) -> any AudioSource,
         makeWriter: @escaping (URL, AVAudioFormat) throws -> any AudioTrackWriter,
         clock: any MatuCore.Clock) {
        self.permissions = permissions
        self.makeMic = makeMic
        self.makeSystem = makeSystem
        self.makeWriter = makeWriter
        self.clock = clock
    }

    // MARK: AudioCapturing

    /// Starts recording into `folder` (created if needed).
    /// - Parameters:
    ///   - mode: `.call` (mic + system audio) or `.inPerson` (mic only).
    ///   - folder: The meeting folder; `mic.caf` and `system.caf` go here.
    /// - Throws: `CaptureError.alreadyRecording`; `CaptureError.permissionDenied`
    ///   before anything is written; `RecorderError.notALiveMode` for
    ///   `.imported`; `CaptureError.writeFailed` if a file cannot be created;
    ///   `RecorderError` when a source cannot start. On any error no recording
    ///   is running and the files this call created are removed.
    public func start(mode: CaptureMode, folder: URL) async throws {
        let callApp: CallApp? = try lock.withLock {
            guard case .idle = phase else { throw CaptureError.alreadyRecording }
            phase = .starting
            return _callApp
        }

        var created: [URL] = []
        var session: Session?
        do {
            for permission in try Self.requiredPermissions(for: mode) {
                let granted: Bool
                switch permission {
                case .microphone: granted = await permissions.microphoneGranted()
                case .systemAudio: granted = await permissions.systemAudioGranted()
                }
                guard granted else { throw CaptureError.permissionDenied(permission) }
            }

            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let s = Session(mode: mode, folder: folder, clock: RecordingClock(clock: clock))
            session = s
            s.mic = try makeTrack(name: Self.micFileName, source: makeMic(), in: folder, created: &created)
            if mode == .call {
                s.system = try makeTrack(name: Self.systemFileName, source: makeSystem(callApp),
                                         in: folder, created: &created)
            }

            lock.withLock {
                s.clock.start()
                phase = .active(s)
            }

            for track in s.tracks {
                let name = track.name
                try await track.source.start(
                    onBuffer: { [weak self] buffer in self?.received(buffer, on: name) },
                    onError: { [weak self] message in self?.fail(track: name, message: message) },
                    onRestart: { [weak self] in self?.padToRecordedTime(track: name) })
            }
        } catch {
            if let session {
                for track in session.tracks {
                    track.sink.close()
                    await track.source.stop()
                    track.writer.close()
                }
            }
            for url in created { try? FileManager.default.removeItem(at: url) }
            lock.withLock { phase = .idle }
            throw error
        }
    }

    /// Stops writing until `resume()`. No-op when not recording or already paused.
    public func pause() async {
        lock.withLock {
            guard case .active(let s) = phase, s.failure == nil else { return }
            s.clock.pause()
            s.tracks.forEach { $0.sink.isPaused = true }
            s.micLevel = 0
            s.systemLevel = 0
        }
    }

    /// Continues after `pause()`. No-op while already recording.
    /// - Throws: `CaptureError.notRecording` with no recording;
    ///   `CaptureError.writeFailed` if the recording stopped on a failure.
    public func resume() async throws {
        try lock.withLock {
            guard case .active(let s) = phase else { throw CaptureError.notRecording }
            if let failure = s.failure { throw failure }
            s.clock.resume()
            s.tracks.forEach { $0.sink.isPaused = false }
        }
    }

    /// Stops recording and closes the files.
    /// - Returns: The files and the recorded duration, excluding pauses.
    /// - Throws: `CaptureError.notRecording` with no recording;
    ///   `CaptureError.writeFailed` if the recording had stopped on a failure
    ///   (the partial files are left in the folder).
    public func stop() async throws -> RecordingResult {
        let (s, duration): (Session, Double) = try lock.withLock {
            guard case .active(let s) = phase else { throw CaptureError.notRecording }
            phase = .starting // blocks a new start until the sources are down
            let duration = s.clock.stop()
            s.tracks.forEach { $0.sink.close() }
            return (s, duration)
        }

        for track in s.tracks {
            await track.source.stop()
            track.writer.close()
        }
        lock.withLock { phase = .idle }

        if let failure = s.failure { throw failure }
        return RecordingResult(
            micFile: s.folder.appendingPathComponent(Self.micFileName),
            systemFile: s.system == nil ? nil : s.folder.appendingPathComponent(Self.systemFileName),
            duration: duration)
    }

    /// Seconds recorded so far, excluding pauses. Frozen after a failure.
    public var elapsed: Double {
        get async {
            lock.withLock {
                guard case .active(let s) = phase else { return 0 }
                return s.clock.elapsed
            }
        }
    }

    /// Latest input levels (see `LevelMeter`). 0 while paused; `system` is
    /// `nil` unless recording a call.
    public var levels: AudioLevels {
        get async {
            lock.withLock {
                guard case .active(let s) = phase else { return AudioLevels(mic: 0, system: nil) }
                return AudioLevels(mic: s.micLevel, system: s.mode == .call ? s.systemLevel : nil)
            }
        }
    }

    // MARK: Internals

    private func makeTrack(name: String, source: any AudioSource, in folder: URL,
                           created: inout [URL]) throws -> Track {
        let format = try source.bufferFormat()
        let url = folder.appendingPathComponent(name)
        let writer: any AudioTrackWriter
        do {
            writer = try makeWriter(url, format)
        } catch {
            throw CaptureError.writeFailed("\(name): \(error.localizedDescription)")
        }
        created.append(url)
        let sink = TrackSink<AVAudioPCMBuffer>(
            write: { try writer.write($0) },
            onFailure: { [weak self] message in self?.fail(track: name, message: message) })
        return Track(name: name, source: source, format: format, writer: writer, sink: sink)
    }

    private func received(_ buffer: AVAudioPCMBuffer, on name: String) {
        lock.lock()
        guard case .active(let s) = phase,
              let track = s.tracks.first(where: { $0.name == name })
        else { lock.unlock(); return }
        lock.unlock()

        guard track.sink.receive(buffer) else { return }
        lock.withLock { track.framesWritten += AVAudioFramePosition(buffer.frameLength) }
        var level: Float = 0
        if let data = buffer.floatChannelData {
            level = LevelMeter.rms(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
        }
        lock.lock()
        if !track.sink.isPaused {
            if name == Self.micFileName { s.micLevel = level } else { s.systemLevel = level }
        }
        lock.unlock()
    }

    /// Writes silence to `name`'s file until it is as long as the recorded
    /// time, after its source reopened on a new device.
    ///
    /// Why: the seconds a device switch takes produce no buffers. Without
    /// filling them, everything the microphone records afterwards would sit
    /// earlier in `mic.caf` than it happened, out of step with `system.caf`
    /// and with the notes. Recorded time excludes pauses, as the files do,
    /// so a switch during a pause adds nothing for the pause.
    private func padToRecordedTime(track name: String) {
        lock.lock()
        guard case .active(let s) = phase, s.failure == nil,
              let track = s.tracks.first(where: { $0.name == name })
        else { lock.unlock(); return }
        let target = AVAudioFramePosition((s.clock.elapsed * track.format.sampleRate).rounded())
        var missing = target - track.framesWritten
        lock.unlock()

        // At most one second per buffer, so a long gap never needs one huge
        // allocation.
        let chunk = AVAudioFramePosition(track.format.sampleRate)
        while missing > 0 {
            let frames = AVAudioFrameCount(min(missing, chunk))
            guard let silence = AVAudioPCMBuffer(pcmFormat: track.format, frameCapacity: frames) else { return }
            silence.frameLength = frames
            // A new buffer's memory is not documented to be zeroed.
            let list = UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList)
            for b in list where b.mData != nil { memset(b.mData, 0, Int(b.mDataByteSize)) }
            guard track.sink.receive(silence, evenWhilePaused: true) else { return }
            lock.withLock { track.framesWritten += AVAudioFramePosition(frames) }
            missing -= AVAudioFramePosition(frames)
        }
    }

    private func fail(track name: String, message: String) {
        lock.lock()
        guard case .active(let s) = phase, s.failure == nil else { lock.unlock(); return }
        let error = CaptureError.writeFailed("\(name): \(message)")
        s.failure = error
        s.clock.stop()
        s.micLevel = 0
        s.systemLevel = 0
        let tracks = s.tracks
        let callback = _onFailure
        lock.unlock()

        tracks.forEach { $0.sink.close() }
        Task {
            callback?(error)
            for track in tracks { await track.source.stop() }
        }
    }
}
