import AVFAudio
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

// MARK: - Test doubles

private struct FakePermissions: CapturePermissionChecking {
    var mic = true
    var system = true
    func microphoneGranted() async -> Bool { mic }
    func systemAudioGranted() async -> Bool { system }
}

/// A source that emits buffers only when the test asks it to.
private final class FakeSource: AudioSource, @unchecked Sendable {
    let format: AVAudioFormat
    var failToStart: Error?
    private(set) var started = false
    private(set) var stopped = false
    private var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var onError: (@Sendable (String) -> Void)?
    private var onRestart: (@Sendable () -> Void)?

    init(sampleRate: Double = 16_000) {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    }

    func bufferFormat() throws -> AVAudioFormat { format }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onError: @escaping @Sendable (String) -> Void,
               onRestart: @escaping @Sendable () -> Void) async throws {
        if let failToStart { throw failToStart }
        self.onBuffer = onBuffer
        self.onError = onError
        self.onRestart = onRestart
        started = true
    }

    func stop() async { stopped = true; onBuffer = nil }

    /// Emits `frames` frames of a constant `value`.
    func emit(frames: Int, value: Float = 0.25) {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames { b.floatChannelData![0][i] = value }
        onBuffer?(b)
    }

    func fail(_ message: String) { onError?(message) }

    /// Reports that the source reopened on a new device, as `MicSource` does
    /// after the microphone changes.
    func restarted() { onRestart?() }
}

private struct DiskFull: Error, CustomStringConvertible {
    var description: String { "No space left on device" }
}

private final class FailingWriter: AudioTrackWriter {
    func write(_ buffer: AVAudioPCMBuffer) throws { throw DiskFull() }
    func close() {}
}

private final class FailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _errors: [CaptureError] = []
    var errors: [CaptureError] { lock.lock(); defer { lock.unlock() }; return _errors }
    func add(_ e: CaptureError) { lock.lock(); _errors.append(e); lock.unlock() }
}

private struct Rig {
    let clock = ManualClock()
    let mic = FakeSource()
    let system = FakeSource(sampleRate: 48_000)
    let folder: URL
    let recorder: MeetingRecorder

    init(permissions: FakePermissions = FakePermissions(), failingWriter: Bool = false) {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("matu-recorder-\(UUID().uuidString)")
        let mic = self.mic, system = self.system
        recorder = MeetingRecorder(
            permissions: permissions,
            makeMic: { mic },
            makeSystem: { _ in system },
            makeWriter: { url, format in
                failingWriter ? FailingWriter() as any AudioTrackWriter : try CAFTrackWriter(url: url, format: format)
            },
            clock: clock)
    }

    func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    func frames(_ name: String) throws -> AVAudioFramePosition {
        try AVAudioFile(forReading: folder.appendingPathComponent(name)).length
    }

    /// The first channel of a track, as float samples.
    func samples(_ name: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: folder.appendingPathComponent(name))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                      frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}

// MARK: - Tests

/// Tests for the Audio capture block, run with
/// fake sources so no microphone or screen-recording permission is needed.
@Suite("MeetingRecorder")
struct MeetingRecorderTests {
    @Test("Required permissions: call needs mic and system audio, in person needs mic")
    func requiredPermissions() throws {
        #expect(try MeetingRecorder.requiredPermissions(for: .call) == [.microphone, .systemAudio])
        #expect(try MeetingRecorder.requiredPermissions(for: .inPerson) == [.microphone])
    }

    @Test("Imported is not a live capture mode")
    func importedRejected() async {
        #expect(throws: RecorderError.notALiveMode(.imported)) {
            try MeetingRecorder.requiredPermissions(for: .imported)
        }
        let rig = Rig()
        await #expect(throws: RecorderError.notALiveMode(.imported)) {
            try await rig.recorder.start(mode: .imported, folder: rig.folder)
        }
        #expect(rig.files().isEmpty)
    }

    @Test("Guard: microphone denied throws before anything is written")
    func micDenied() async {
        let rig = Rig(permissions: FakePermissions(mic: false))
        await #expect(throws: CaptureError.permissionDenied(.microphone)) {
            try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        }
        #expect(!FileManager.default.fileExists(atPath: rig.folder.path))
        #expect(!rig.mic.started)
    }

    @Test("Guard: call mode without system-audio permission refuses to start, never mic only")
    func systemDenied() async {
        let rig = Rig(permissions: FakePermissions(system: false))
        await #expect(throws: CaptureError.permissionDenied(.systemAudio)) {
            try await rig.recorder.start(mode: .call, folder: rig.folder)
        }
        #expect(!FileManager.default.fileExists(atPath: rig.folder.path))
        #expect(!rig.mic.started)
        #expect(!rig.system.started)
    }

    @Test("In-person mode does not ask for system audio")
    func inPersonIgnoresSystemPermission() async throws {
        let rig = Rig(permissions: FakePermissions(system: false))
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        #expect(rig.mic.started)
        #expect(!rig.system.started)
        let result = try await rig.recorder.stop()
        #expect(result.systemFile == nil)
    }

    @Test("Guard: system audio failing to start stops the mic and leaves no files")
    func systemStartFails() async {
        let rig = Rig()
        rig.system.failToStart = RecorderError.callAppNotRunning(bundleID: "us.zoom.xos")
        await #expect(throws: RecorderError.callAppNotRunning(bundleID: "us.zoom.xos")) {
            try await rig.recorder.start(mode: .call, folder: rig.folder)
        }
        #expect(rig.mic.stopped)
        #expect(rig.files().isEmpty)
        // The recorder is usable again afterwards.
        rig.system.failToStart = nil
        await #expect(throws: Never.self) {
            try await rig.recorder.start(mode: .call, folder: rig.folder)
        }
    }

    @Test("Functional: a call writes mic.caf and system.caf; paused audio and time are left out")
    func callRecording() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .call, folder: rig.folder)
        rig.mic.emit(frames: 1600)        // 0.1 s at 16 kHz
        rig.system.emit(frames: 4800)     // 0.1 s at 48 kHz
        rig.clock.advance(10)
        await rig.recorder.pause()
        rig.mic.emit(frames: 1600)        // dropped
        rig.system.emit(frames: 4800)     // dropped
        rig.clock.advance(30)
        #expect(await rig.recorder.elapsed == 10)
        try await rig.recorder.resume()
        rig.mic.emit(frames: 800)
        rig.clock.advance(5)
        let result = try await rig.recorder.stop()

        #expect(result.duration == 15)
        #expect(result.micFile == rig.folder.appendingPathComponent("mic.caf"))
        #expect(result.systemFile == rig.folder.appendingPathComponent("system.caf"))
        #expect(rig.files() == ["mic.caf", "system.caf"])
        #expect(try rig.frames("mic.caf") == 2400)
        #expect(try rig.frames("system.caf") == 4800)
        #expect(rig.mic.stopped && rig.system.stopped)
    }

    @Test("Starting twice throws alreadyRecording")
    func alreadyRecording() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        await #expect(throws: CaptureError.alreadyRecording) {
            try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        }
        _ = try await rig.recorder.stop()
    }

    @Test("Stop or resume without a recording throws notRecording")
    func notRecording() async {
        let rig = Rig()
        await #expect(throws: CaptureError.notRecording) { try await rig.recorder.stop() }
        await #expect(throws: CaptureError.notRecording) { try await rig.recorder.resume() }
    }

    @Test("Stopping while paused gives the time up to the pause")
    func stopWhilePaused() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        rig.clock.advance(7)
        await rig.recorder.pause()
        rig.clock.advance(100)
        #expect(try await rig.recorder.stop().duration == 7)
    }

    @Test("Guard: a disk write failure stops the recording and is reported")
    func writeFails() async throws {
        let rig = Rig(failingWriter: true)
        let box = FailureBox()
        rig.recorder.onFailure = { box.add($0) }
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        rig.mic.emit(frames: 160)
        rig.clock.advance(3)
        // Give the recorder's stop task a moment to stop the source.
        for _ in 0..<100 where !rig.mic.stopped { try await Task.sleep(for: .milliseconds(5)) }
        #expect(rig.mic.stopped)
        #expect(box.errors == [.writeFailed("mic.caf: No space left on device")])
        await #expect(throws: CaptureError.writeFailed("mic.caf: No space left on device")) {
            try await rig.recorder.resume()
        }
        await #expect(throws: CaptureError.writeFailed("mic.caf: No space left on device")) {
            try await rig.recorder.stop()
        }
        // Elapsed stopped counting at the failure.
        rig.clock.advance(50)
        #expect(await rig.recorder.elapsed <= 3)
    }

    @Test("Guard: system audio stopping mid-call is a loud failure, not a mic-only call")
    func systemStreamDies() async throws {
        let rig = Rig()
        let box = FailureBox()
        rig.recorder.onFailure = { box.add($0) }
        try await rig.recorder.start(mode: .call, folder: rig.folder)
        rig.system.fail("System audio stopped: user revoked access")
        for _ in 0..<100 where !rig.mic.stopped { try await Task.sleep(for: .milliseconds(5)) }
        #expect(rig.mic.stopped)
        #expect(box.errors == [.writeFailed("system.caf: System audio stopped: user revoked access")])
        await #expect(throws: CaptureError.self) { try await rig.recorder.stop() }
    }

    @Test("Levels: mic level follows the signal; system is nil in person and set in calls")
    func levels() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        #expect(await rig.recorder.levels == AudioLevels(mic: 0, system: nil))
        rig.mic.emit(frames: 160, value: 1)
        #expect(await rig.recorder.levels.mic == 1)
        await rig.recorder.pause()
        #expect(await rig.recorder.levels.mic == 0)
        _ = try await rig.recorder.stop()

        let call = Rig()
        try await call.recorder.start(mode: .call, folder: call.folder)
        call.system.emit(frames: 480, value: 1)
        #expect(await call.recorder.levels.system == 1)
        _ = try await call.recorder.stop()
    }

    @Test("The recorder can record again after stop (fresh clock)")
    func reuse() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        rig.clock.advance(4)
        #expect(try await rig.recorder.stop().duration == 4)
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        rig.clock.advance(1)
        #expect(try await rig.recorder.stop().duration == 1)
    }

    @Test("Functional: a microphone change mid-call pads the gap with silence and keeps recording")
    func micDeviceChange() async throws {
        let rig = Rig()
        let box = FailureBox()
        rig.recorder.onFailure = { box.add($0) }
        try await rig.recorder.start(mode: .call, folder: rig.folder)
        rig.mic.emit(frames: 16_000)              // 1 s at 16 kHz
        rig.system.emit(frames: 3 * 48_000)
        rig.clock.advance(3)                      // the switch left 2 s without mic audio
        rig.mic.restarted()
        rig.mic.emit(frames: 8_000, value: 0.5)   // 0.5 s from the new device
        rig.clock.advance(0.5)
        let result = try await rig.recorder.stop()

        #expect(box.errors.isEmpty)
        #expect(result.duration == 3.5)
        #expect(try rig.frames("mic.caf") == 3 * 16_000 + 8_000)
        let mic = try rig.samples("mic.caf")
        #expect(mic[16_000..<48_000].allSatisfy { $0 == 0 })
        #expect(mic[48_000] == 0.5)
    }

    @Test("Guard: no silence is added when the mic is not behind the recording time")
    func micRestartWithoutGap() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        rig.mic.emit(frames: 16_000)
        rig.clock.advance(0.5)                    // mic ahead of the clock
        rig.mic.restarted()
        _ = try await rig.recorder.stop()
        #expect(try rig.frames("mic.caf") == 16_000)
    }

    @Test("Guard: the gap is measured in recorded time, so a pause adds no silence")
    func micRestartAcrossPause() async throws {
        let rig = Rig()
        try await rig.recorder.start(mode: .inPerson, folder: rig.folder)
        rig.mic.emit(frames: 16_000)
        rig.clock.advance(2)                      // 1 s of mic missing before the pause
        await rig.recorder.pause()
        rig.clock.advance(60)
        rig.mic.restarted()                       // the device changes while paused
        try await rig.recorder.resume()
        rig.mic.emit(frames: 4_000)
        rig.clock.advance(0.25)
        let result = try await rig.recorder.stop()
        #expect(result.duration == 2.25)
        #expect(try rig.frames("mic.caf") == 2 * 16_000 + 4_000)
    }

    @Test("Same input buffers give byte-identical files (determinism)")
    func deterministicFiles() async throws {
        func record() async throws -> (Data, Data, Double) {
            let rig = Rig()
            try await rig.recorder.start(mode: .call, folder: rig.folder)
            rig.mic.emit(frames: 1000, value: 0.5)
            rig.system.emit(frames: 3000, value: -0.25)
            rig.clock.advance(2)
            let r = try await rig.recorder.stop()
            return (try Data(contentsOf: r.micFile), try Data(contentsOf: r.systemFile!), r.duration)
        }
        let a = try await record()
        let b = try await record()
        #expect(a.0 == b.0)
        #expect(a.1 == b.1)
        #expect(a.2 == b.2)
    }
}
