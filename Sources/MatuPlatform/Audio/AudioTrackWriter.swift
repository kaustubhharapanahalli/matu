import AVFAudio
import CoreMedia
import Foundation
import MatuCore

/// Writes one track's buffers to disk. Abstracted so the recorder's failure
/// handling can be tested with a writer that fails on purpose.
protocol AudioTrackWriter: AnyObject {
    /// Appends `buffer`.
    /// - Throws: When the buffer cannot be written (disk full, removed volume,
    ///   or a buffer whose format differs from the file's).
    func write(_ buffer: AVAudioPCMBuffer) throws
    /// Finishes the file. Further writes fail.
    func close()
}

/// Errors from the audio capture adapter that the shared `CaptureError`
/// cannot express.
public enum RecorderError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `start(mode:folder:)` was called with `.imported`, which is not a live
    /// capture. Imported files go through `AudioImport.prepare`.
    case notALiveMode(CaptureMode)
    /// No input device is available (sample rate or channel count is 0).
    case noMicrophone
    /// The chosen call app is not running, so its audio cannot be captured.
    /// Never silently widened to all system audio.
    case callAppNotRunning(bundleID: String)
    /// No display to attach the system-audio stream to.
    case noDisplay
    /// A buffer arrived in a format other than the one the file was opened with.
    case formatMismatch(expected: String, got: String)
    /// A capture source failed to start.
    case sourceFailed(String)

    /// A plain sentence for the user.
    public var description: String {
        switch self {
        case .notALiveMode(let m): return "\(m.rawValue) is not a live capture mode"
        case .noMicrophone: return "No microphone is available"
        case .callAppNotRunning(let id): return "The call app \(id) is not running"
        case .noDisplay: return "No display found for system-audio capture"
        case .formatMismatch(let e, let g): return "Audio format changed: expected \(e), got \(g)"
        case .sourceFailed(let s): return "Capture failed to start: \(s)"
        }
    }
}

/// Short, stable text for a format, for error messages and comparisons.
func describe(_ format: AVAudioFormat) -> String {
    "\(Int(format.sampleRate)) Hz, \(format.channelCount) ch, \(format.commonFormat.rawValue)\(format.isInterleaved ? " interleaved" : "")"
}

/// Writes a CAF file holding 16-bit integer linear PCM at the source's sample
/// rate and channel count. Buffers are 32-bit float (the processing format);
/// `AVAudioFile` converts on write.
///
/// Why 16-bit PCM: lossless for speech, half the size of float
/// (about 345 MB per hour for 48 kHz mono), and every sample rate a
/// microphone can report is accepted, which is not true of AAC.
final class CAFTrackWriter: AudioTrackWriter {
    private let file: AVAudioFile
    private let expected: AVAudioFormat

    /// - Parameters:
    ///   - url: File to create (overwritten if present).
    ///   - format: Format of the buffers that will be written. Must be float32.
    /// - Throws: If the file cannot be created.
    init(url: URL, format: AVAudioFormat) throws {
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        if format.channelCount > 2, let layout = format.channelLayout {
            settings[AVChannelLayoutKey] = Data(bytes: layout.layout,
                                                count: MemoryLayout<AudioChannelLayout>.size)
        }
        file = try AVAudioFile(forWriting: url, settings: settings,
                               commonFormat: .pcmFormatFloat32,
                               interleaved: format.isInterleaved)
        expected = format
    }

    func write(_ buffer: AVAudioPCMBuffer) throws {
        let f = buffer.format
        guard f.sampleRate == expected.sampleRate, f.channelCount == expected.channelCount,
              f.commonFormat == expected.commonFormat, f.isInterleaved == expected.isInterleaved
        else {
            throw RecorderError.formatMismatch(expected: describe(expected), got: describe(f))
        }
        try file.write(from: buffer)
    }

    func close() { file.close() }
}

/// Copies the PCM samples of a `CMSampleBuffer` (from ScreenCaptureKit or
/// `AVAssetReader`) into a new `AVAudioPCMBuffer`.
enum PCMBufferConversion {
    struct ConversionError: Error, CustomStringConvertible {
        var description: String
    }

    /// - Parameters:
    ///   - sampleBuffer: An audio sample buffer holding linear PCM.
    /// - Returns: A buffer in the sample buffer's own format, or `nil` when it
    ///   holds no frames.
    /// - Throws: `ConversionError` when the buffer has no audio format or the
    ///   copy fails.
    static func pcmBuffer(from sampleBuffer: CMSampleBuffer) throws -> AVAudioPCMBuffer? {
        guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer),
              CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Audio
        else { throw ConversionError(description: "sample buffer is not audio") }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: desc)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))
        else { throw ConversionError(description: "cannot allocate buffer for \(describe(format))") }
        buffer.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        guard status == noErr else {
            throw ConversionError(description: "CMSampleBufferCopyPCMDataIntoAudioBufferList failed (\(status))")
        }
        return buffer
    }
}
