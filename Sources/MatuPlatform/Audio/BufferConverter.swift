import AVFAudio

/// Converts one input's buffers to a fixed format, keeping the resampler's
/// state from buffer to buffer.
///
/// Why: a track's file is opened in the microphone's format when recording
/// starts. When the microphone changes mid-meeting (AirPods connect, a
/// headset is unplugged), the new device often has another sample rate or
/// channel count, and the file cannot take its buffers as they are. The
/// recording used to stop at that point. Converting keeps it going in one
/// file.
final class BufferConverter {
    /// The format buffers must arrive in.
    let source: AVAudioFormat
    /// The format buffers are returned in.
    let target: AVAudioFormat
    /// `nil` when the formats are the same and buffers pass through.
    private let converter: AVAudioConverter?

    /// - Parameters:
    ///   - source: The input device's format.
    ///   - target: The format the track's file was opened with.
    /// - Throws: `RecorderError.formatMismatch` when no converter exists
    ///   between the two formats.
    init(from source: AVAudioFormat, to target: AVAudioFormat) throws {
        self.source = source
        self.target = target
        if source == target {
            converter = nil
            return
        }
        guard let c = AVAudioConverter(from: source, to: target) else {
            throw RecorderError.formatMismatch(expected: describe(target), got: describe(source))
        }
        // Mix all input channels into the output's, rather than keeping only
        // the first ones.
        c.downmix = true
        converter = c
    }

    /// Converts one buffer.
    ///
    /// - Parameter buffer: A buffer in `source`'s format.
    /// - Returns: The same buffer when no conversion is needed; otherwise a
    ///   new buffer in `target`'s format, or `nil` when the resampler is
    ///   still holding every frame it was given.
    /// - Throws: `RecorderError.formatMismatch` for a buffer in another
    ///   format, or the converter's error.
    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        guard buffer.format == source else {
            throw RecorderError.formatMismatch(expected: describe(source), got: describe(buffer.format))
        }
        guard let converter else { return buffer }
        let ratio = target.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        // The converter asks for input in pieces of its own size, often
        // smaller than the buffer, and stops when its output is full while
        // still holding converted frames. So hand it the frames it asks for,
        // in order, and call it again until it reports the input used up.
        var offset: AVAudioFrameCount = 0
        var sliceError: Error?
        var pieces: [AVAudioPCMBuffer] = []
        var status: AVAudioConverterOutputStatus
        repeat {
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
                throw RecorderError.formatMismatch(expected: describe(target), got: describe(source))
            }
            var error: NSError?
            status = converter.convert(to: out, error: &error) { wanted, inputStatus in
                guard offset < buffer.frameLength, sliceError == nil else {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                let count = min(wanted, buffer.frameLength - offset)
                do {
                    let slice = try Self.slice(buffer, from: offset, count: count)
                    offset += count
                    inputStatus.pointee = .haveData
                    return slice
                } catch {
                    sliceError = error
                    inputStatus.pointee = .noDataNow
                    return nil
                }
            }
            if let sliceError { throw sliceError }
            if status == .error {
                throw error ?? RecorderError.formatMismatch(expected: describe(target), got: describe(source))
            }
            if out.frameLength > 0 { pieces.append(out) }
        } while status == .haveData
        return try Self.join(pieces, format: target)
    }

    /// The pieces as one buffer, or `nil` when there are none.
    private static func join(_ pieces: [AVAudioPCMBuffer], format: AVAudioFormat) throws -> AVAudioPCMBuffer? {
        guard pieces.count > 1 else { return pieces.first }
        let total = pieces.reduce(0) { $0 + $1.frameLength }
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total), let to = out.floatChannelData
        else { throw RecorderError.formatMismatch(expected: "float32 PCM", got: describe(format)) }
        let stride = format.isInterleaved ? Int(format.channelCount) : 1
        let planes = format.isInterleaved ? 1 : Int(format.channelCount)
        var at = 0
        for piece in pieces {
            guard let from = piece.floatChannelData else { continue }
            for c in 0..<planes {
                (to[c] + at * stride).update(from: from[c], count: Int(piece.frameLength) * stride)
            }
            at += Int(piece.frameLength)
        }
        out.frameLength = total
        return out
    }

    /// A copy of `count` frames of `buffer` starting at `start`.
    private static func slice(_ buffer: AVAudioPCMBuffer, from start: AVAudioFrameCount,
                              count: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        if start == 0, count == buffer.frameLength { return buffer }
        guard let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: count),
              let from = buffer.floatChannelData, let to = out.floatChannelData
        else {
            throw RecorderError.formatMismatch(expected: "float32 PCM", got: describe(buffer.format))
        }
        out.frameLength = count
        let stride = buffer.format.isInterleaved ? Int(buffer.format.channelCount) : 1
        let planes = buffer.format.isInterleaved ? 1 : Int(buffer.format.channelCount)
        for c in 0..<planes {
            (to[c]).update(from: from[c] + Int(start) * stride, count: Int(count) * stride)
        }
        return out
    }
}
