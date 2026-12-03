import AVFAudio
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Live recordings with the real microphone and ScreenCaptureKit. They show
/// permission dialogs the first time, so they run only when a person sets
/// both MATU_LIVE=1 and MATU_LIVE_CAPTURE=1 and is at the Mac.
private let liveCapture = ProcessInfo.processInfo.environment["MATU_LIVE"] == "1"
    && ProcessInfo.processInfo.environment["MATU_LIVE_CAPTURE"] == "1"

@Suite("MeetingRecorder live", .serialized)
struct MeetingRecorderLiveTests {
    private func record(_ mode: CaptureMode, seconds: UInt64) async throws -> RecordingResult {
        let folder = Fixtures.temporaryFolder("live-\(mode.rawValue)")
        let recorder = MeetingRecorder()
        try await recorder.start(mode: mode, folder: folder)
        try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
        let levels = await recorder.levels
        print("[live] \(mode.rawValue) levels: mic \(levels.mic) system \(String(describing: levels.system))")
        return try await recorder.stop()
    }

    @Test("Live: in-person mode records about 3 s from the microphone",
          .enabled(if: liveCapture, "needs MATU_LIVE=1, MATU_LIVE_CAPTURE=1 and microphone permission"))
    func liveInPerson() async throws {
        let result = try await record(.inPerson, seconds: 3)
        let mic = try AVAudioFile(forReading: result.micFile)
        let seconds = Double(mic.length) / mic.fileFormat.sampleRate
        print("[live] mic.caf \(seconds) s at \(mic.fileFormat.sampleRate) Hz")
        #expect(result.systemFile == nil)
        #expect(abs(seconds - 3) < 0.5)
        #expect(abs(result.duration - 3) < 0.5)
    }

    @Test("Live: call mode records microphone and system audio for about 3 s",
          .enabled(if: liveCapture, "needs MATU_LIVE=1, MATU_LIVE_CAPTURE=1, microphone and Screen & System Audio Recording permission"))
    func liveCall() async throws {
        let result = try await record(.call, seconds: 3)
        let system = try #require(result.systemFile)
        let file = try AVAudioFile(forReading: system)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        print("[live] system.caf \(seconds) s at \(file.fileFormat.sampleRate) Hz, \(file.fileFormat.channelCount) ch")
        // System audio buffers arrive only while something plays; allow silence gaps.
        #expect(seconds <= 3.5)
        #expect(FileManager.default.fileExists(atPath: result.micFile.path))
    }
}
