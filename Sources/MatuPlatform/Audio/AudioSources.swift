import AVFoundation
import CoreGraphics
import Foundation
import os
import MatuCore
import MatuObjC
import ScreenCaptureKit

/// One live audio input (microphone or system audio). Abstracted so the
/// recorder can be tested with sources that emit synthetic buffers.
protocol AudioSource: AnyObject {
    /// The format of the buffers `start` will deliver. Known before starting,
    /// so the file can be created up front.
    /// - Throws: `RecorderError.noMicrophone` when there is no input device.
    func bufferFormat() throws -> AVAudioFormat
    /// Starts delivering buffers on an audio thread.
    /// - Parameters:
    ///   - onBuffer: Called for every buffer.
    ///   - onError: Called if the source stops by itself (device removed,
    ///     stream stopped by the system).
    ///   - onRestart: Called when the source reopened on a new device after a
    ///     gap, before the first buffer from that device. Buffers keep the
    ///     format of `bufferFormat()`.
    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onError: @escaping @Sendable (String) -> Void,
               onRestart: @escaping @Sendable () -> Void) async throws
    /// Stops delivering buffers. Safe to call more than once.
    func stop() async
}

/// Permission checks, abstracted so tests can deny them.
protocol CapturePermissionChecking: Sendable {
    /// `true` when the app may use the microphone. May show the system prompt
    /// the first time.
    func microphoneGranted() async -> Bool
    /// `true` when the app has "Screen & System Audio Recording" access.
    func systemAudioGranted() async -> Bool
}

/// The real checks.
struct SystemPermissions: CapturePermissionChecking {
    func microphoneGranted() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func systemAudioGranted() async -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // Shows the system prompt once; a denied app is not asked again and
        // the user must enable it in System Settings. Either way, the answer
        // for this attempt is "not granted" unless access is already on.
        return CGRequestScreenCaptureAccess()
    }
}

/// Microphone through `AVAudioEngine`'s input node. Buffers are delivered in
/// the format the input had when recording started (usually 48 kHz float32,
/// one or more channels).
///
/// When the input device changes mid-recording (AirPods connect, a headset is
/// unplugged, the default input is switched), the engine stops itself. The
/// source then reopens on the new default input, converts its buffers to the
/// starting format, and calls `onRestart` before the first of them. Only if
/// no input can be opened after a few tries does it call `onError`.
///
/// While a device is switching, the input node can report its old format
/// while the hardware already runs a new one: AirPods move to Bluetooth
/// hands-free at 24 kHz while the node still says 48 kHz. Installing a tap
/// then raises an Objective-C exception that Swift cannot catch, which
/// crashed Matu. ``tapFormat(hardware:client:)`` refuses that state first,
/// as an ordinary error the reopen loop retries.
final class MicSource: AudioSource, @unchecked Sendable {
    /// How many times to try opening the new input after a change. The
    /// waits between them add up to 6.2 s, longer than the 3 s Core Audio
    /// waits for a Bluetooth headset to change format.
    static let reopenAttempts = 6
    /// The wait before the first retry; it doubles each time. A device that
    /// is still connecting often reports no input for a moment.
    static let firstRetryDelay = 0.2

    private let engine = AVAudioEngine()
    /// Serialises start, reopen and stop.
    private let queue = DispatchQueue(label: "matu.mic")
    private var observer: NSObjectProtocol?
    private var target: AVAudioFormat?
    private var stopped = false
    private var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var onError: (@Sendable (String) -> Void)?
    private var onRestart: (@Sendable () -> Void)?

    func bufferFormat() throws -> AVAudioFormat {
        let f = engine.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw RecorderError.noMicrophone }
        return f
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onError: @escaping @Sendable (String) -> Void,
               onRestart: @escaping @Sendable () -> Void) async throws {
        try queue.sync {
            let format = try bufferFormat()
            target = format
            stopped = false
            self.onBuffer = onBuffer
            self.onError = onError
            self.onRestart = onRestart
            try open(target: format)
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self] _ in
                self?.queue.async { self?.reopen() }
            }
        }
    }

    func stop() async {
        queue.sync {
            stopped = true
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    /// Installs the tap on the current input, converting to `target`, and
    /// starts the engine. Runs on `queue`.
    /// - Parameter beforeStart: Called once the tap is in place, before any
    ///   buffer can arrive.
    private func open(target: AVAudioFormat, beforeStart: () -> Void = {}) throws {
        let format = try Self.tapFormat(hardware: engine.inputNode.inputFormat(forBus: 0),
                                        client: try bufferFormat())
        let converter = try BufferConverter(from: format, to: target)
        let onBuffer = self.onBuffer
        let onError = self.onError
        let reported = OSAllocatedUnfairLock(initialState: false)
        // The format check above narrows the window but cannot close it: the
        // device can still change before this call, which then raises.
        try catchingObjCException {
            engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                do {
                    if let converted = try converter.convert(buffer) { onBuffer?(converted) }
                } catch {
                    let first = reported.withLock { done in defer { done = true }; return !done }
                    if first { onError?("The microphone's audio could not be converted: \(error)") }
                }
            }
        }
        beforeStart()
        engine.prepare()
        do {
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw RecorderError.sourceFailed("microphone: \(error.localizedDescription)")
        }
    }

    /// The format to tap the input in, once the input node agrees with the
    /// hardware.
    /// - Parameters:
    ///   - hardware: The input node's input format (the device).
    ///   - client: Its output format, which the tap must use.
    /// - Returns: `client`.
    /// - Throws: ``RecorderError/sourceFailed(_:)`` when the two differ in
    ///   sample rate or channel count, because the device is still changing.
    static func tapFormat(hardware: AVAudioFormat, client: AVAudioFormat) throws -> AVAudioFormat {
        guard hardware.sampleRate == client.sampleRate, hardware.channelCount == client.channelCount else {
            throw RecorderError.sourceFailed(
                "microphone is still changing (device \(Int(hardware.sampleRate)) Hz, \(hardware.channelCount) ch; "
                    + "engine \(Int(client.sampleRate)) Hz, \(client.channelCount) ch)")
        }
        return client
    }

    /// After a device change: reopens on the new input, retrying while it
    /// settles. Runs on `queue`.
    private func reopen() {
        guard !stopped, let target else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        var delay = Self.firstRetryDelay
        var lastError: Error = RecorderError.noMicrophone
        for attempt in 1...Self.reopenAttempts {
            do {
                try open(target: target, beforeStart: { onRestart?() })
                return
            } catch {
                lastError = error
                engine.inputNode.removeTap(onBus: 0)
                if attempt < Self.reopenAttempts {
                    Thread.sleep(forTimeInterval: delay)
                    delay *= 2
                    if stopped { return }
                }
            }
        }
        onError?("The microphone changed and no microphone could be opened (\(lastError))")
    }
}

/// System audio through ScreenCaptureKit: an `SCStream` with
/// `capturesAudio = true` and `excludesCurrentProcessAudio = true`, attached to
/// the main display with a 2×2, one-frame-per-second video configuration that
/// is discarded. Audio is requested as 48 kHz mono.
///
/// With `callApp` set, the content filter includes only that app
/// (`SCContentFilter(display:including:exceptingWindows:)`), which restricts
/// the audio to it. If the app is not running, `start` throws
/// `RecorderError.callAppNotRunning` rather than capturing everything.
final class SystemAudioSource: NSObject, AudioSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let sampleRate: Double = 48_000
    static let channels: AVAudioChannelCount = 1

    private let callApp: CallApp?
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "matu.system-audio")
    private var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var onError: (@Sendable (String) -> Void)?

    init(callApp: CallApp?) {
        self.callApp = callApp
    }

    func bufferFormat() throws -> AVAudioFormat {
        AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: Self.channels)!
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onError: @escaping @Sendable (String) -> Void,
               onRestart: @escaping @Sendable () -> Void) async throws {
        self.onBuffer = onBuffer
        self.onError = onError
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch let e as NSError where e.domain == SCStreamErrorDomain
            && e.code == SCStreamError.Code.userDeclined.rawValue {
            throw CaptureError.permissionDenied(.systemAudio)
        }
        guard let display = content.displays.first else { throw RecorderError.noDisplay }

        let filter: SCContentFilter
        if let callApp {
            guard let app = content.applications.first(where: { $0.bundleIdentifier == callApp.bundleID })
            else { throw RecorderError.callAppNotRunning(bundleID: callApp.bundleID) }
            filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        }

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Int(Self.sampleRate)
        config.channelCount = Int(Self.channels)
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        // A screen output too, so ScreenCaptureKit does not log a dropped
        // frame for every video frame; the frames are ignored.
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        do {
            try await stream.startCapture()
        } catch {
            throw RecorderError.sourceFailed("system audio: \(error.localizedDescription)")
        }
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        do {
            if let buffer = try PCMBufferConversion.pcmBuffer(from: sampleBuffer) {
                onBuffer?(buffer)
            }
        } catch {
            onError?("System audio could not be read: \(error)")
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onError?("System audio stopped: \(error.localizedDescription)")
    }
}
