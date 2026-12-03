import Foundation
import Testing
@testable import MatuPlatform

/// Tests for the level lines of the Audio capture block.
@Suite("LevelMeter")
struct LevelMeterTests {
    private func level(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { LevelMeter.rms($0) }
    }

    @Test("No samples gives level 0")
    func empty() { #expect(level([]) == 0) }

    @Test("Silence gives level 0")
    func silence() { #expect(level([Float](repeating: 0, count: 512)) == 0) }

    @Test("A full-scale square wave (RMS 1, 0 dBFS) gives level 1")
    func fullScale() {
        #expect(level([1, -1, 1, -1]) == 1)
    }

    @Test("Above full scale is clamped to 1")
    func clipped() { #expect(level([4, -4]) == 1) }

    @Test("-30 dBFS is half way on the -60…0 dB scale")
    func halfWay() {
        let amplitude = Float(pow(10.0, -30.0 / 20.0)) // RMS of a square wave = amplitude
        let v = level([amplitude, -amplitude, amplitude, -amplitude])
        #expect(abs(v - 0.5) < 0.001)
    }

    @Test("At or below the -60 dB floor gives 0")
    func belowFloor() {
        let a = Float(pow(10.0, -70.0 / 20.0))
        #expect(level([a, -a]) == 0)
    }

    @Test("Louder input never gives a lower level (monotonic)")
    func monotonic() {
        var last: Float = -1
        for step in 0...40 {
            let a = Float(step) / 40
            let v = level([a, -a, a, -a])
            #expect(v >= last)
            last = v
        }
    }

    @Test("NaN or infinite samples give 0, not NaN")
    func nonFinite() {
        #expect(level([.nan, 0.5]) == 0)
        #expect(level([.infinity]) == 0)
    }
}
