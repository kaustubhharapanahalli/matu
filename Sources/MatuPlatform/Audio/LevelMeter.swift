import Foundation

/// Turns a buffer of audio samples into the 0…1 value drawn by the recorder's
/// level lines.
///
/// Scale: the root-mean-square (RMS) of the samples is converted to decibels
/// relative to full scale (dBFS, where RMS 1.0 is 0 dB), then mapped linearly
/// from `floorDecibels…0` dB onto `0…1`. A decibel scale is used because
/// loudness is perceived logarithmically: on a linear RMS scale normal speech
/// (around -30 to -20 dBFS) would barely move the line.
public enum LevelMeter {
    /// The quietest level shown; anything at or below it is drawn as 0.
    public static let floorDecibels: Float = -60

    /// The display level of `samples`.
    ///
    /// - Parameters:
    ///   - samples: Mono float samples, nominally in -1…1.
    /// - Returns: A value in 0…1. Empty input, silence, and buffers containing
    ///   NaN or infinity return 0; input above full scale returns 1.
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sumOfSquares = 0.0
        for s in samples {
            guard s.isFinite else { return 0 }
            sumOfSquares += Double(s) * Double(s)
        }
        let rms = (sumOfSquares / Double(samples.count)).squareRoot()
        guard rms > 0 else { return 0 }
        let db = Float(20 * log10(rms))
        let level = (db - floorDecibels) / -floorDecibels
        return min(1, max(0, level))
    }
}
