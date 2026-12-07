import AVFAudio
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Tests for importing an audio or video file. They use the committed fixtures and files written on the
/// fly, so no speech model or permission is needed.
@Suite("AudioImport")
struct AudioImportTests {
    /// Writes `seconds` of a 440 Hz tone at 44.1 kHz stereo into `url`, in
    /// the format implied by `settings`.
    private func writeTone(to url: URL, settings: [String: Any], seconds: Double = 1) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let frames = AVAudioFrameCount(44_100 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for ch in 0..<2 {
            for i in 0..<Int(frames) {
                buffer.floatChannelData![ch][i] = 0.3 * sin(2 * .pi * 440 * Float(i) / 44_100)
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        file.close()
    }

    @Test("Functional: the CAF fixture becomes mic.caf with the same length and rate")
    func cafFixture() async throws {
        let folder = Fixtures.temporaryFolder("import")
        let out = try await AudioImport.prepare(Fixtures.me, into: folder)
        #expect(out == folder.appendingPathComponent("mic.caf"))
        let source = try AVAudioFile(forReading: Fixtures.me)
        let result = try AVAudioFile(forReading: out)
        #expect(result.length == source.length)
        #expect(result.fileFormat.sampleRate == 16_000)
        #expect(result.fileFormat.channelCount == 1)
    }

    @Test("WAV and AAC (m4a) files are imported", arguments: ["wav", "m4a"])
    func formats(ext: String) async throws {
        let folder = Fixtures.temporaryFolder("import-\(ext)")
        let input = folder.appendingPathComponent("input.\(ext)")
        let settings: [String: Any] = ext == "wav"
            ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
               AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
            : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2]
        try writeTone(to: input, settings: settings)
        let out = try await AudioImport.prepare(input, into: folder)
        let result = try AVAudioFile(forReading: out)
        #expect(result.fileFormat.sampleRate == 44_100)
        // AAC adds encoder priming and padding; allow 0.1 s either way.
        #expect(abs(Double(result.length) - 44_100) < 4_410)
    }

    /// Regression (CI, 2026-12-04): decoding blocked the Swift concurrency
    /// thread pool. With as many imports at once as the pool has threads,
    /// each waited inside `copyNextSampleBuffer` for work that needed a free
    /// pool thread, and the whole test run froze on the 3-core runner.
    @Test("guard: more imports at once than CPU cores all finish (decoding never blocks the shared thread pool)",
          .timeLimit(.minutes(1)))
    func concurrentImportsFinish() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let folder = Fixtures.temporaryFolder("import-many")
        let input = folder.appendingPathComponent("input.wav")
        try writeTone(to: input, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100,
                                            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                                            AVLinearPCMIsFloatKey: false])
        let outputs = try await withThrowingTaskGroup(of: URL.self) { group in
            for i in 0..<count {
                group.addTask { try await AudioImport.prepare(input, into: folder.appendingPathComponent("m\(i)")) }
            }
            return try await group.reduce(into: [URL]()) { $0.append($1) }
        }
        #expect(outputs.count == count)
    }

    @Test("Same input gives a byte-identical mic.caf (determinism)")
    func deterministic() async throws {
        let a = try await AudioImport.prepare(Fixtures.others, into: Fixtures.temporaryFolder("det-a"))
        let b = try await AudioImport.prepare(Fixtures.others, into: Fixtures.temporaryFolder("det-b"))
        #expect(try Data(contentsOf: a) == Data(contentsOf: b))
    }

    @Test("Guard: a file that is not audio throws unreadableAudio and leaves no mic.caf")
    func notAudio() async throws {
        let folder = Fixtures.temporaryFolder("import-bad")
        let bad = folder.appendingPathComponent("notes.mp3")
        try Data("this is not audio".utf8).write(to: bad)
        await #expect(throws: TranscriptionError.self) {
            try await AudioImport.prepare(bad, into: folder)
        }
        do {
            _ = try await AudioImport.prepare(bad, into: folder)
        } catch let TranscriptionError.unreadableAudio(message) {
            #expect(message.contains("notes.mp3"))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("mic.caf").path))
    }

    @Test("Guard: a missing file throws unreadableAudio")
    func missing() async {
        let folder = Fixtures.temporaryFolder("import-missing")
        await #expect(throws: TranscriptionError.self) {
            try await AudioImport.prepare(folder.appendingPathComponent("nope.m4a"), into: folder)
        }
    }

    @Test("Guard: importing a meeting's own mic.caf onto itself is refused")
    func sameFile() async throws {
        let folder = Fixtures.temporaryFolder("import-self")
        let mic = folder.appendingPathComponent("mic.caf")
        try FileManager.default.copyItem(at: Fixtures.me, to: mic)
        await #expect(throws: TranscriptionError.self) {
            try await AudioImport.prepare(mic, into: folder)
        }
        #expect(try AVAudioFile(forReading: mic).length > 0)
    }
}
