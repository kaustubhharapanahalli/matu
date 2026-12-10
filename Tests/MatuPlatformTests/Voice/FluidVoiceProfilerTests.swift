import AVFAudio
import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Small audio and model-folder fixtures for the voice adapter.
enum VoiceTestFiles {
    /// Writes `seconds` of a quiet 220 Hz tone as a 16 kHz mono wav.
    static func tone(seconds: Double, in folder: URL, name: String = "tone.wav") throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ])
        let frames = AVAudioFrameCount(seconds * 16_000)
        if frames > 0 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            let samples = try #require(buffer.floatChannelData?[0])
            for i in 0..<Int(frames) { samples[i] = 0.1 * Float(sin(2 * Double.pi * 220 * Double(i) / 16_000)) }
            try file.write(from: buffer)
        }
        return url
    }

    /// A folder with every required name present but holding no real model.
    static func hollowModels(in folder: URL) throws -> URL {
        for name in FluidVoiceProfiler.requiredFiles where name.hasSuffix(".mlmodelc") {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: folder.appendingPathComponent("plda-parameters.json"))
        return folder
    }

    /// `plda-parameters.json` in FluidAudio's layout, holding `psi`.
    static func pldaJSON(_ psi: [Float]) -> Data {
        let bytes = psi.withUnsafeBytes { Data($0) }
        let text = #"{"tensors": {"psi": {"dtype": "float32", "data_base64": "\#(bytes.base64EncodedString())"}}}"#
        return Data(text.utf8)
    }
}

@Suite("Voices: FluidAudio adapter")
struct FluidVoiceProfilerTests {
    private func raw(_ start: Double, _ end: Double, _ speaker: String) -> FluidVoiceProfiler.RawTurn {
        FluidVoiceProfiler.RawTurn(start: start, end: end, speaker: speaker)
    }

    @Test("The model id names the embedding model and the FluidAudio release in Package.resolved")
    func modelIDMatchesResolvedVersion() throws {
        let resolved = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Package.resolved")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: resolved)) as? [String: Any])
        let pins = try #require(json["pins"] as? [[String: Any]])
        let fluid = try #require(pins.first { ($0["identity"] as? String) == "fluidaudio" })
        let version = try #require((fluid["state"] as? [String: Any])?["version"] as? String)
        #expect(FluidVoiceProfiler.fluidAudioVersion == version)
        #expect(FluidVoiceProfiler.modelIdentifier == "wespeaker-resnet34-lm@fluidaudio-\(version)")
        let profiler = FluidVoiceProfiler(modelsFolder: FileManager.default.temporaryDirectory)
        #expect(profiler.modelID == FluidVoiceProfiler.modelIdentifier)
    }

    @Test("The models live in speaker-diarization under the models root, where ModelHub.download puts them")
    func folderLayout() {
        let root = URL(fileURLWithPath: "/x/Models", isDirectory: true)
        #expect(FluidVoiceProfiler.modelsFolder(in: root).path == "/x/Models/speaker-diarization")
        #expect(FluidVoiceProfiler.defaultModelsRoot.path.hasSuffix("Library/Application Support/Matu/Models"))
    }

    @Test("An empty folder is missing every file, in a fixed order")
    func missingFilesListed() {
        let folder = Fixtures.temporaryFolder("voice-empty")
        #expect(FluidVoiceProfiler.missingFiles(in: folder) == FluidVoiceProfiler.requiredFiles)
        #expect(!FluidVoiceProfiler.isInstalled(in: folder))
        #expect(FluidVoiceProfiler.requiredFiles == [
            "Segmentation.mlmodelc", "FBank.mlmodelc", "Embedding.mlmodelc", "PldaRho.mlmodelc", "plda-parameters.json",
        ])
    }

    @Test("A folder with every file is installed")
    func hollowFolderIsInstalled() throws {
        let folder = try VoiceTestFiles.hollowModels(in: Fixtures.temporaryFolder("voice-hollow"))
        #expect(FluidVoiceProfiler.missingFiles(in: folder).isEmpty)
        #expect(FluidVoiceProfiler.isInstalled(in: folder))
    }

    @Test("Guard: a voice count below one, exact or upper bound, is refused", arguments: [0, -3])
    func guardBadHint(hint: Int) async throws {
        let folder = Fixtures.temporaryFolder("voice-hint")
        let audio = try VoiceTestFiles.tone(seconds: 1, in: folder)
        let profiler = FluidVoiceProfiler(modelsFolder: folder)
        await #expect(throws: VoiceProfilingError.invalidExpectedVoices(hint)) {
            _ = try await profiler.turns(in: audio, voices: .atMost(hint))
        }
        await #expect(throws: VoiceProfilingError.invalidExpectedVoices(hint)) {
            _ = try await profiler.turns(in: audio, voices: .exactly(hint))
        }
    }

    @Test("Guard: a file that is not there is unreadable audio")
    func guardMissingAudio() async throws {
        let folder = Fixtures.temporaryFolder("voice-noaudio")
        let profiler = FluidVoiceProfiler(modelsFolder: folder)
        await #expect {
            _ = try await profiler.turns(in: folder.appendingPathComponent("none.caf"), voices: .unknown)
        } throws: { error in
            guard case VoiceProfilingError.unreadableAudio(let file, _) = error else { return false }
            return file == "none.caf"
        }
    }

    @Test("Guard: bytes that are not audio are unreadable audio")
    func guardGarbageAudio() async throws {
        let folder = Fixtures.temporaryFolder("voice-garbage")
        let url = folder.appendingPathComponent("system.caf")
        try Data("not audio at all".utf8).write(to: url)
        await #expect {
            _ = try await FluidVoiceProfiler(modelsFolder: folder).turns(in: url, voices: .atMost(2))
        } throws: { error in
            guard case VoiceProfilingError.unreadableAudio(let file, _) = error else { return false }
            return file == "system.caf"
        }
    }

    @Test("Guard: a recording with no samples is empty audio, not zero voices")
    func guardEmptyAudio() async throws {
        let folder = Fixtures.temporaryFolder("voice-emptyaudio")
        let audio = try VoiceTestFiles.tone(seconds: 0, in: folder, name: "mic.wav")
        await #expect(throws: VoiceProfilingError.emptyAudio(file: "mic.wav")) {
            _ = try await FluidVoiceProfiler(modelsFolder: folder).turns(in: audio, voices: .unknown)
        }
    }

    @Test("Guard: missing models are reported by name, and nothing is downloaded")
    func guardModelMissing() async throws {
        let folder = Fixtures.temporaryFolder("voice-nomodels")
        let audio = try VoiceTestFiles.tone(seconds: 1, in: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Embedding.mlmodelc"),
                                                withIntermediateDirectories: true)
        await #expect(throws: VoiceProfilingError.modelMissing(
            folder: folder.path,
            missing: ["Segmentation.mlmodelc", "FBank.mlmodelc", "PldaRho.mlmodelc", "plda-parameters.json"])) {
            _ = try await FluidVoiceProfiler(modelsFolder: folder).turns(in: audio, voices: .unknown)
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(after == ["Embedding.mlmodelc", "tone.wav"])
    }

    @Test("Guard: files that are not a model fail to load, naming the model")
    func guardModelLoadFailed() async throws {
        let folder = try VoiceTestFiles.hollowModels(in: Fixtures.temporaryFolder("voice-hollowload"))
        let audio = try VoiceTestFiles.tone(seconds: 1, in: folder)
        await #expect {
            _ = try await FluidVoiceProfiler(modelsFolder: folder).turns(in: audio, voices: .unknown)
        } throws: { error in
            guard case VoiceProfilingError.modelLoadFailed(let name, _) = error else { return false }
            return name == "Segmentation.mlmodelc"
        }
    }

    @Test("The PLDA psi tensor decodes from base64 float32")
    func psiDecodes() throws {
        let folder = Fixtures.temporaryFolder("voice-psi")
        let url = folder.appendingPathComponent("plda-parameters.json")
        try VoiceTestFiles.pldaJSON([1.5, -2, 0.25]).write(to: url)
        #expect(try FluidVoiceProfiler.loadPsi(from: url) == [1.5, -2, 0.25])
    }

    @Test("Guard: a PLDA file without a psi tensor, or with an empty one, fails to load",
          arguments: [#"{}"#, #"{"tensors": {"psi": {"data_base64": ""}}}"#, #"not json"#])
    func guardBadPsi(text: String) throws {
        let folder = Fixtures.temporaryFolder("voice-badpsi")
        let url = folder.appendingPathComponent("plda-parameters.json")
        try Data(text.utf8).write(to: url)
        #expect {
            try FluidVoiceProfiler.loadPsi(from: url)
        } throws: { error in
            guard case VoiceProfilingError.modelLoadFailed(let name, _) = error else { return false }
            return name == "plda-parameters.json"
        }
    }

    @Test("An upper bound sets the most speakers, an exact count the number, and no count leaves it free")
    func hintMapsToMaxSpeakers() {
        let free = FluidVoiceProfiler.configuration(voices: .unknown).clustering
        #expect(free.maxSpeakers == nil && free.minSpeakers == nil && free.numSpeakers == nil)
        let bounded = FluidVoiceProfiler.configuration(voices: .atMost(4)).clustering
        #expect(bounded.maxSpeakers == 4 && bounded.minSpeakers == nil && bounded.numSpeakers == nil)
        let exact = FluidVoiceProfiler.configuration(voices: .exactly(3)).clustering
        #expect(exact.numSpeakers == 3 && exact.minSpeakers == nil && exact.maxSpeakers == nil)
    }

    @Test("Turns that round to no samples are dropped before embedding")
    func shortTurnsDropped() {
        let kept = FluidVoiceProfiler.embeddable(
            [raw(1, 1, "S1"), raw(2, 2.00001, "S1"), raw(3, 4, "S2"), raw(5, 4, "S1")], sampleRate: 16_000)
        #expect(kept == [raw(3, 4, "S2")])
    }

    @Test("Clusters are numbered by first appearance in time, and turns come out in time order")
    func clustersRenumbered() throws {
        let turns = try FluidVoiceProfiler.turns(
            from: [raw(5, 8, "S1"), raw(0, 5, "S3"), raw(8, 9, "S3")],
            embeddings: [[0, 1], [1, 0], [1, 1]], model: "m@1")
        #expect(turns.map(\.cluster) == [0, 1, 0])
        #expect(turns.map(\.start) == [0, 5, 8])
        #expect(turns.map(\.embedding.vector) == [[1, 0], [0, 1], [1, 1]])
        #expect(turns.allSatisfy { $0.embedding.model == "m@1" })
    }

    @Test("Guard: an embedding count that does not match the turns is a diarisation failure")
    func guardEmbeddingCount() {
        #expect {
            try FluidVoiceProfiler.turns(from: [raw(0, 1, "S1")], embeddings: [], model: "m@1")
        } throws: { error in
            if case VoiceProfilingError.diarizationFailed = error { return true }
            return false
        }
    }

    @Test("Determinism: the same raw turns in any order give the same voices")
    func determinism() throws {
        let raws = [raw(5, 8, "S1"), raw(0, 5, "S3"), raw(8, 9, "S3")]
        let vectors: [[Float]] = [[0, 1], [1, 0], [1, 1]]
        let a = try FluidVoiceProfiler.turns(from: raws, embeddings: vectors, model: "m@1")
        let b = try FluidVoiceProfiler.turns(from: raws.reversed(), embeddings: vectors.reversed(), model: "m@1")
        #expect(a == b)
    }

    @Test("Every error reads as one plain sentence naming what to do or what failed")
    func errorText() {
        let missing = VoiceProfilingError.modelMissing(folder: "/m", missing: ["Embedding.mlmodelc"])
        #expect(missing.description == "The voice models are not installed (missing Embedding.mlmodelc in /m). Download them in Settings, People.")
        #expect(VoiceProfilingError.emptyAudio(file: "mic.caf").description == "mic.caf has no audio to split into voices.")
        #expect(VoiceProfilingError.invalidExpectedVoices(0).description
            == "The expected number of voices must be at least 1 (it was 0).")
    }
}
