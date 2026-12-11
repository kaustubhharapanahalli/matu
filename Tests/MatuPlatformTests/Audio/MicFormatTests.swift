import AVFAudio
import Foundation
import Testing
@testable import MatuPlatform

/// The microphone tap's format check. Why: switching to AirPods moves the
/// input to Bluetooth hands-free (24 kHz) while the engine still reports the
/// old 48 kHz; installing a tap in the stale format raises an Objective-C
/// exception that Swift cannot catch, and Matu crashed. The check turns that
/// into an ordinary error, which the reopen loop retries.
@Suite("Microphone: tap format")
struct MicFormatTests {
    static func format(_ rate: Double, _ channels: AVAudioChannelCount) -> AVAudioFormat {
        AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    }

    @Test func matchingFormatsGiveTheTapFormat() throws {
        let f = try MicSource.tapFormat(hardware: Self.format(24_000, 1), client: Self.format(24_000, 1))
        #expect(f.sampleRate == 24_000 && f.channelCount == 1)
    }

    @Test func aStaleRateIsAnErrorNotACrash() {
        #expect(throws: RecorderError.self) {
            try MicSource.tapFormat(hardware: Self.format(24_000, 1), client: Self.format(48_000, 1))
        }
    }

    @Test func aStaleChannelCountIsAnError() {
        #expect(throws: RecorderError.self) {
            try MicSource.tapFormat(hardware: Self.format(48_000, 2), client: Self.format(48_000, 1))
        }
    }

    @Test func retriesOutlastABluetoothSwitch() {
        // Core Audio waits 3 s for a Bluetooth format change before giving up;
        // the reopen retries must wait longer than that in total.
        var total = 0.0, d = MicSource.firstRetryDelay
        for _ in 1..<MicSource.reopenAttempts { total += d; d *= 2 }
        #expect(total > 3)
    }
}
