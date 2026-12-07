import AVFoundation
import Foundation
import MatuCore

/// Prepares an audio or video file the user brought in (an imported
/// meeting) so the transcriber can read it: its first audio track is
/// decoded and written as `mic.caf` in the meeting folder.
public enum AudioImport {
    /// The file name written into the meeting folder.
    public static let outputName = "mic.caf"

    /// Decodes the first audio track of `file` into `folder/mic.caf`
    /// (16-bit PCM, the source's sample rate and channel count).
    ///
    /// - Parameters:
    ///   - file: Any file AVFoundation can read: m4a, mp3, wav, caf, mov, mp4.
    ///   - folder: The meeting folder. Created if missing.
    /// - Returns: The URL of the written `mic.caf`.
    /// - Throws: `TranscriptionError.unreadableAudio` naming the file when it
    ///   is missing, has no audio track, cannot be decoded, is the output file
    ///   itself, or the output cannot be written. A partial `mic.caf` is
    ///   deleted on failure.
    public static func prepare(_ file: URL, into folder: URL) async throws -> URL {
        let out = folder.appendingPathComponent(outputName)
        let name = file.lastPathComponent
        func fail(_ why: String) -> TranscriptionError { .unreadableAudio("\(name): \(why)") }

        guard file.standardizedFileURL.resolvingSymlinksInPath()
                != out.standardizedFileURL.resolvingSymlinksInPath()
        else { throw fail("is already the meeting's \(outputName)") }
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw fail("file not found") }

        let asset = AVURLAsset(url: file)
        let track: AVAssetTrack
        let source: AudioStreamBasicDescription
        do {
            guard let first = try await asset.loadTracks(withMediaType: .audio).first else {
                throw fail("no audio track")
            }
            track = first
            guard let desc = try await track.load(.formatDescriptions).first,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                  asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0
            else { throw fail("audio track has no usable format") }
            source = asbd
        } catch let e as TranscriptionError {
            throw e
        } catch {
            throw fail(error.localizedDescription)
        }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.mSampleRate,
                                         channels: source.mChannelsPerFrame, interleaved: true)
        else { throw fail("unsupported channel count \(source.mChannelsPerFrame)") }

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The read loop blocks: `copyNextSampleBuffer` waits for decoding
        // done elsewhere, which can itself need a Swift concurrency thread.
        // Run on the shared pool, enough imports at once used every pool
        // thread and nothing could finish (the 3-core CI runner froze,
        // 2026-12-04). Its own queue keeps the pool free.
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            decodeQueue.async {
                done.resume(with: Result {
                    try decode(asset: asset, track: track, source: source, format: format, to: out, fail: fail)
                })
            }
        }
        return out
    }

    /// Serial queues would make imports wait on each other; a concurrent
    /// queue runs each on its own thread, outside the Swift concurrency pool.
    private static let decodeQueue = DispatchQueue(label: "matu.audio-import", attributes: .concurrent)

    /// The blocking part of `prepare`: reads every sample of `track` and
    /// writes it to `out`. Deletes a partial `out` on failure.
    private static func decode(asset: AVURLAsset, track: AVAssetTrack, source: AudioStreamBasicDescription,
                               format: AVAudioFormat, to out: URL,
                               fail: (String) -> TranscriptionError) throws {
        do {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: source.mSampleRate,
                AVNumberOfChannelsKey: source.mChannelsPerFrame,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw fail("cannot decode audio track") }
            reader.add(output)
            let writer = try CAFTrackWriter(url: out, format: format)
            defer { writer.close() }
            guard reader.startReading() else {
                throw fail(reader.error?.localizedDescription ?? "cannot start reading")
            }
            while let sample = output.copyNextSampleBuffer() {
                if let buffer = try PCMBufferConversion.pcmBuffer(from: sample) {
                    try writer.write(buffer)
                }
            }
            if reader.status == .failed {
                throw fail(reader.error?.localizedDescription ?? "decoding failed")
            }
        } catch {
            try? FileManager.default.removeItem(at: out)
            if let e = error as? TranscriptionError { throw e }
            throw fail(String(describing: error))
        }
    }
}
