import AVFAudio
import Testing
@testable import MatuPlatform

private func buffer(_ format: AVAudioFormat, frames: Int, value: Float) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    b.frameLength = AVAudioFrameCount(frames)
    for c in 0..<Int(format.channelCount) {
        for i in 0..<frames { b.floatChannelData![c][i] = value }
    }
    return b
}

private func samples(_ b: AVAudioPCMBuffer) -> [Float] {
    Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
}

/// Tests for the converter that keeps a reopened microphone's buffers in
/// the format the recording's file was opened with.
@Suite("BufferConverter")
struct BufferConverterTests {
    let mono24 = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    let stereo48 = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    @Test("The same format passes buffers through untouched")
    func passThrough() throws {
        let c = try BufferConverter(from: mono24, to: mono24)
        let b = buffer(mono24, frames: 480, value: 0.3)
        #expect(try c.convert(b) === b)
    }

    @Test("A new device's rate and channels are converted to the file's format")
    func resamplesAndDownmixes() throws {
        let c = try BufferConverter(from: stereo48, to: mono24)
        var out: [Float] = []
        for _ in 0..<10 {
            let converted = try #require(try c.convert(buffer(stereo48, frames: 4_800, value: 0.5)))
            #expect(converted.format == mono24)
            out += samples(converted)
        }
        // 1 s of input (10 × 4,800 frames at 48 kHz) is about 24,000 frames
        // at 24 kHz; the resampler may hold back a few frames of latency.
        #expect(abs(out.count - 24_000) <= 100)
        // Past the resampler's start-up, a constant signal stays constant.
        #expect(out[2_000..<out.count - 200].allSatisfy { abs($0 - 0.5) < 0.01 })
    }

    @Test("The same input gives the same output (determinism)")
    func deterministic() throws {
        func run() throws -> [Float] {
            let c = try BufferConverter(from: stereo48, to: mono24)
            return try (0..<3).flatMap { i in
                samples(try #require(try c.convert(buffer(stereo48, frames: 4_800, value: Float(i) / 4))))
            }
        }
        #expect(try run() == run())
    }

    @Test("Guard: a buffer in another format than the converter's source is refused")
    func wrongInputFormat() throws {
        let c = try BufferConverter(from: stereo48, to: mono24)
        #expect(throws: RecorderError.self) {
            try c.convert(buffer(mono24, frames: 480, value: 0.1))
        }
    }
}
