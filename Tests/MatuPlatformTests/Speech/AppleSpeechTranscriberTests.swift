import AVFAudio
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

private let live = ProcessInfo.processInfo.environment["MATU_LIVE"] == "1"

/// Tests for the Transcriber block.
@Suite("AppleSpeechTranscriber")
struct AppleSpeechTranscriberTests {
    private let enUS = Locale(identifier: "en_US")

    @Test("Guard: a file that is not audio throws unreadableAudio (checked before any model)")
    func unreadable() async throws {
        let folder = Fixtures.temporaryFolder("stt-bad")
        let bad = folder.appendingPathComponent("mic.caf")
        try Data("garbage".utf8).write(to: bad)
        await #expect(throws: TranscriptionError.self) {
            try await AppleSpeechTranscriber().transcribe(file: bad, speaker: .me, locale: enUS)
        }
        do {
            _ = try await AppleSpeechTranscriber().transcribe(file: bad, speaker: .me, locale: enUS)
            Issue.record("expected an error")
        } catch let e as TranscriptionError {
            guard case .unreadableAudio = e else { Issue.record("wrong error \(e)"); return }
        }
    }

    @Test("Guard: a missing file throws unreadableAudio")
    func missing() async {
        let url = Fixtures.temporaryFolder("stt-missing").appendingPathComponent("system.caf")
        await #expect(throws: TranscriptionError.self) {
            try await AppleSpeechTranscriber().transcribe(file: url, speaker: .others, locale: enUS)
        }
    }

    @Test("An audio file with no frames gives no segments")
    func emptyAudio() async throws {
        let url = Fixtures.temporaryFolder("stt-empty").appendingPathComponent("mic.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        _ = try AVAudioFile(forWriting: url, settings: format.settings)
        let segments = try await AppleSpeechTranscriber().transcribe(file: url, speaker: .me, locale: enUS)
        #expect(segments.isEmpty)
    }

    // MARK: Live (MATU_LIVE=1): needs the en_US speech model on this Mac.

    /// At least 80% of the spoken words must appear. Not 100%: `say` voices
    /// are synthetic and the recogniser may write "homepage" as "home page",
    /// split or merge a word, or mishear one; a regression that breaks
    /// transcription drops far below 80%, while ordinary recognition variance
    /// stays above it. Counted as distinct words, case-insensitive.
    static let requiredWordFraction = 0.8

    private func checkFixture(_ url: URL, text: String, speaker: Speaker) async throws {
        let duration = try {
            let f = try AVAudioFile(forReading: url)
            return Double(f.length) / f.fileFormat.sampleRate
        }()
        let segments = try await AppleSpeechTranscriber().transcribe(file: url, speaker: speaker, locale: enUS)
        let transcript = segments.map(\.text).joined(separator: " ")
        print("[live] \(url.lastPathComponent) (\(String(format: "%.2f", duration)) s):")
        for s in segments {
            print(String(format: "[live]   %6.2f–%6.2f  %@", s.start, s.end, s.text))
        }
        let expected = Set(Fixtures.words(text))
        let heard = Set(Fixtures.words(transcript))
        let found = expected.intersection(heard)
        let fraction = Double(found.count) / Double(expected.count)
        print("[live]   words found \(found.count)/\(expected.count) = \(String(format: "%.2f", fraction)); missing: \(expected.subtracting(heard).sorted())")

        #expect(!segments.isEmpty)
        #expect(fraction >= Self.requiredWordFraction)
        for s in segments {
            #expect(s.speaker == speaker)
            #expect(s.start >= 0)
            #expect(s.end >= s.start)
            #expect(s.end <= duration + 0.05) // 50 ms for rounding of the last frame
        }
        #expect(segments == segments.sorted { $0.start < $1.start })
    }

    @Test("Live: the 'me' fixture is transcribed with its words and in-clip times",
          .enabled(if: live, "needs MATU_LIVE=1 and the en_US speech model"))
    func liveMe() async throws {
        try await checkFixture(Fixtures.me, text: Fixtures.meText, speaker: .me)
    }

    @Test("Live: the 'others' fixture is transcribed with its words and in-clip times",
          .enabled(if: live, "needs MATU_LIVE=1 and the en_US speech model"))
    func liveOthers() async throws {
        try await checkFixture(Fixtures.others, text: Fixtures.othersText, speaker: .others)
    }

    @Test("Live: transcribing the same file twice gives the same segments (determinism)",
          .enabled(if: live, "needs MATU_LIVE=1 and the en_US speech model"))
    func liveDeterministic() async throws {
        let t = AppleSpeechTranscriber()
        let a = try await t.transcribe(file: Fixtures.me, speaker: .me, locale: enUS)
        let b = try await t.transcribe(file: Fixtures.me, speaker: .me, locale: enUS)
        #expect(a == b)
    }

    @Test("Live: an imported file goes through AudioImport and the transcriber end to end",
          .enabled(if: live, "needs MATU_LIVE=1 and the en_US speech model"))
    func liveImportPipeline() async throws {
        let folder = Fixtures.temporaryFolder("stt-import")
        let mic = try await AudioImport.prepare(Fixtures.others, into: folder)
        try await checkFixture(mic, text: Fixtures.othersText, speaker: .room)
    }

    @Test("Live: model status reports en_US and an unsupported language as such",
          .enabled(if: live, "needs MATU_LIVE=1 and the Speech framework"))
    func liveStatus() async {
        let en = await AppleSpeechTranscriber.modelStatus(for: enUS)
        print("[live] en_US model status: \(en.rawValue)")
        #expect(en != .unsupported)
        let xx = await AppleSpeechTranscriber.modelStatus(for: Locale(identifier: "xx_XX"))
        #expect(xx == .unsupported)
    }
}
