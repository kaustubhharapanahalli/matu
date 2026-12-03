import AVFAudio
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Where the functional tests find the real models: `MATU_VOICE_MODELS`
/// (a models root), else `.models` at the package root.
private let modelsRoot: URL = {
    if let path = ProcessInfo.processInfo.environment["MATU_VOICE_MODELS"] {
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    return URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".models", isDirectory: true)
}()
private let modelsFolder = FluidVoiceProfiler.modelsFolder(in: modelsRoot)
private let modelsPresent = FluidVoiceProfiler.isInstalled(in: modelsFolder)
private let skipReason = Comment(rawValue:
    "voice models not found in \(modelsFolder.path); set MATU_VOICE_DOWNLOAD=1 once to fetch them")

/// Two synthetic voices taking turns, built with `say` and `afconvert`.
enum TwoVoiceFixture {
    struct Built {
        var file: URL
        /// Where the voice changes, in seconds.
        var switches: [Double]
        var voices: [String]
    }

    static let lines: [(voice: String, text: String)] = [
        ("Samantha", "Thanks for joining. I wanted to go over the results from last week before the deadline."),
        ("Daniel", "Sure. The new model beat the baseline on both datasets, but only by a small margin."),
        ("Samantha", "That is good to hear. Did you run the ablation on the attention block as well?"),
        ("Daniel", "Not yet. I will start it tonight and share the numbers with everyone tomorrow morning."),
    ]

    /// Gap of silence between turns, in seconds.
    static let gap = 0.4

    static func build(in folder: URL) throws -> Built {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        var pieces: [AVAudioPCMBuffer] = []
        for (i, line) in lines.enumerated() {
            let aiff = folder.appendingPathComponent("line\(i).aiff")
            let wav = folder.appendingPathComponent("line\(i).wav")
            try run("/usr/bin/say", ["-v", line.voice, "-o", aiff.path, line.text])
            try run("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff.path, wav.path])
            let file = try AVAudioFile(forReading: wav)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            pieces.append(buffer)
        }
        let out = folder.appendingPathComponent("two-voices.wav")
        let writer = try AVAudioFile(forWriting: out, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ])
        let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(gap * 16_000)))
        silence.frameLength = silence.frameCapacity
        var t = 0.0
        var switches: [Double] = []
        for (i, piece) in pieces.enumerated() {
            if i > 0 {
                try writer.write(from: silence)
                t += gap
                switches.append(t)
            }
            try writer.write(from: piece)
            t += Double(piece.frameLength) / 16_000
        }
        return Built(file: out, switches: switches, voices: lines.map(\.voice))
    }

    private static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "\(tool) exited \(p.terminationStatus)"])
        }
    }
}

@Suite("Voices: FluidAudio adapter, real models", .serialized)
struct FluidVoiceProfilerFunctionalTests {
    @Test("Live: download the voice models into the models root",
          .enabled(if: ProcessInfo.processInfo.environment["MATU_VOICE_DOWNLOAD"] == "1",
                   "downloads from Hugging Face; set MATU_VOICE_DOWNLOAD=1"))
    func download() async throws {
        try await FluidVoiceProfiler.download(to: modelsRoot)
        #expect(FluidVoiceProfiler.isInstalled(in: modelsFolder))
    }

    @Test("Functional: two synthetic voices give two clusters, changing near where the speaker changes",
          .enabled(if: modelsPresent, skipReason))
    func twoVoices() async throws {
        let folder = Fixtures.temporaryFolder("voice-two")
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try TwoVoiceFixture.build(in: folder)
        let profiler = FluidVoiceProfiler(modelsFolder: modelsFolder)
        let turns = try await profiler.turns(in: fixture.file, expectedVoices: 2)

        for t in turns {
            print(String(format: "[voice] %6.2f–%6.2f s  cluster %d", t.start, t.end, t.cluster))
        }
        #expect(Set(turns.map(\.cluster)) == [0, 1])
        #expect(turns.allSatisfy { $0.embedding.model == FluidVoiceProfiler.modelIdentifier && !$0.embedding.vector.isEmpty })
        try MeetingVoices.validate(MeetingVoices(model: profiler.modelID,
                                                 tracks: [TrackVoices(track: .others, turns: turns)], failures: []))

        // Each place the cluster changes, matched to the nearest true switch.
        let changes = zip(turns, turns.dropFirst()).filter { $0.cluster != $1.cluster }.map { ($0.end + $1.start) / 2 }
        #expect(changes.count == fixture.switches.count)
        let errors = fixture.switches.map { s in changes.map { abs($0 - s) }.min() ?? .infinity }
        print("[voice] switches", fixture.switches.map { String(format: "%.2f", $0) },
              "found", changes.map { String(format: "%.2f", $0) },
              "error", errors.map { String(format: "%.2f", $0) })
        #expect(errors.allSatisfy { $0 < 1.0 }, "each voice change within 1 s of the true switch")

        // The same voice is the same cluster each time it speaks.
        func cluster(at time: Double) -> Int? { turns.first { $0.start <= time && time < $0.end }?.cluster }
        let starts = [0.0] + fixture.switches
        let probes = starts.map { $0 + 1.5 }
        let found = probes.map(cluster(at:))
        print("[voice] cluster 1.5 s into each line", found)
        #expect(found[0] != nil && found[0] == found[2])
        #expect(found[1] != nil && found[1] == found[3])
        #expect(found[0] != found[1])
    }

    @Test("Determinism: the same audio gives the same turns twice", .enabled(if: modelsPresent, skipReason))
    func determinism() async throws {
        let folder = Fixtures.temporaryFolder("voice-det")
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try TwoVoiceFixture.build(in: folder)
        let a = try await FluidVoiceProfiler(modelsFolder: modelsFolder).turns(in: fixture.file, expectedVoices: 2)
        let b = try await FluidVoiceProfiler(modelsFolder: modelsFolder).turns(in: fixture.file, expectedVoices: 2)
        #expect(a.map(\.cluster) == b.map(\.cluster))
        #expect(a.map(\.start) == b.map(\.start))
        #expect(a.map(\.end) == b.map(\.end))
    }

    @Test("Functional: silence gives no voices rather than an error", .enabled(if: modelsPresent, skipReason))
    func silence() async throws {
        let folder = Fixtures.temporaryFolder("voice-silence")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("silence.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        do {  // the writer finishes the file when it goes out of scope
            let writer = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000 * 12))
            buffer.frameLength = buffer.frameCapacity
            try writer.write(from: buffer)
        }
        let turns = try await FluidVoiceProfiler(modelsFolder: modelsFolder).turns(in: url, expectedVoices: nil)
        #expect(turns.isEmpty)
    }
}
