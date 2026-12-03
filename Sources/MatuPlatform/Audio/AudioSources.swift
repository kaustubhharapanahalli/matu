import AVFoundation
import CoreGraphics
import Foundation
import MatuCore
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
    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onError: @escaping @Sendable (String) -> Void) async throws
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

/// Microphone through `AVAudioEngine`'s input node, in the node's native
/// format (usually 48 kHz float32, one or more channels).
final class MicSource: AudioSource, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?

    func bufferFormat() throws -> AVAudioFormat {
        let f = engine.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw RecorderError.noMicrophone }
        return f
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onError: @escaping @Sendable (String) -> Void) async throws {
        let format = try bufferFormat()
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            onBuffer(buffer)
        }
        // A device change (headset plugged in, AirPods connecting) stops the
        // engine. Report it instead of silently writing nothing.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in
            onError("The microphone changed during recording (device switched or disconnected)")
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw RecorderError.sourceFailed("microphone: \(error.localizedDescription)")
        }
    }

    func stop() async {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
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
               onError: @escaping @Sendable (String) -> Void) async throws {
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
