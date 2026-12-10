@preconcurrency import AVFoundation
@preconcurrency import CoreML
import FluidAudio
import Foundation
import MatuCore

/// Why a recording could not be split into voices. Each case is a different
/// problem with a different remedy; none of them is turned into "no voices".
public enum VoiceProfilingError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The speaker-count hint was below one.
    case invalidExpectedVoices(Int)
    /// The recording could not be opened or decoded.
    case unreadableAudio(file: String, reason: String)
    /// The recording holds no samples.
    case emptyAudio(file: String)
    /// Model files are not on disk. The app never downloads them by itself.
    case modelMissing(folder: String, missing: [String])
    /// A model file is there but Core ML could not load it.
    case modelLoadFailed(name: String, reason: String)
    /// The models ran and failed.
    case diarizationFailed(reason: String)

    /// A plain sentence for the user.
    public var description: String {
        switch self {
        case .invalidExpectedVoices(let n):
            return "The expected number of voices must be at least 1 (it was \(n))."
        case .unreadableAudio(let file, let reason):
            return "\(file) could not be read for voices: \(reason)"
        case .emptyAudio(let file):
            return "\(file) has no audio to split into voices."
        case .modelMissing(let folder, let missing):
            return "The voice models are not installed (missing \(missing.joined(separator: ", ")) in \(folder)). Download them in Settings, People."
        case .modelLoadFailed(let name, let reason):
            return "The voice model \(name) could not be loaded: \(reason)"
        case .diarizationFailed(let reason):
            return "Splitting the recording into voices failed: \(reason)"
        }
    }
}

/// ``VoiceProfiling`` on FluidAudio's offline pipeline: pyannote
/// segmentation finds who speaks when, WeSpeaker ResNet34-LM embeds each turn,
/// and VBx clustering groups the turns into voices. Everything runs on device
/// through Core ML.
///
/// The models are read from ``modelsFolder`` and never downloaded here; call
/// ``download(to:)`` from an explicit user action. Runs are serialised by the
/// actor, so two meetings never share the Core ML models at the same moment.
///
/// ```swift
/// let profiler = FluidVoiceProfiler(modelsFolder: FluidVoiceProfiler.modelsFolder(in: root))
/// let turns = try await profiler.turns(in: systemAudio, voices: .atMost(3))
/// ```
public actor FluidVoiceProfiler: VoiceProfiling {
    /// The FluidAudio release this adapter is built against; a test checks it
    /// against `Package.resolved`, so a version bump changes ``modelIdentifier``.
    public static let fluidAudioVersion = "0.18.5"

    /// Names the embedding space: voices from another model or release are
    /// never compared with these.
    public static let modelIdentifier = "wespeaker-resnet34-lm@fluidaudio-\(fluidAudioVersion)"

    /// The files the offline pipeline needs, in the order they are reported.
    public static let requiredFiles = [
        ModelNames.OfflineDiarizer.segmentationFile, ModelNames.OfflineDiarizer.fbankFile,
        ModelNames.OfflineDiarizer.embeddingFile, ModelNames.OfflineDiarizer.pldaRhoFile,
        ModelNames.OfflineDiarizer.pldaParameters,
    ]

    /// `~/Library/Application Support/Matu/Models`.
    public static var defaultModelsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Matu/Models", isDirectory: true)
    }

    /// Where ``download(to:)`` puts the models under `root`.
    public static func modelsFolder(in root: URL) -> URL {
        root.appendingPathComponent(Repo.diarizer.folderName, isDirectory: true)
    }

    /// The required files absent from `folder`, in ``requiredFiles`` order.
    public static func missingFiles(in folder: URL) -> [String] {
        requiredFiles.filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    /// Whether every required file is in `folder`.
    public static func isInstalled(in folder: URL) -> Bool { missingFiles(in: folder).isEmpty }

    /// Downloads the offline models from Hugging Face
    /// (FluidInference/speaker-diarization-coreml, CC BY 4.0) into
    /// ``modelsFolder(in:)``. Only ever called from a user's button press.
    ///
    /// - Parameter root: The models root, usually ``defaultModelsRoot``.
    /// - Throws: FluidAudio's download error, or `modelMissing` when the
    ///   download finished without every required file.
    public static func download(to root: URL) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await ModelHub.download(.diarizer, to: root, variant: "offline")
        let folder = modelsFolder(in: root)
        let missing = missingFiles(in: folder)
        if !missing.isEmpty { throw VoiceProfilingError.modelMissing(folder: folder.path, missing: missing) }
    }

    /// The id stored in every voice embedding this profiler makes
    /// (``modelIdentifier``).
    public nonisolated let modelID = FluidVoiceProfiler.modelIdentifier
    /// The folder holding ``requiredFiles``.
    public nonisolated let modelsFolder: URL
    private var models: OfflineDiarizerModels?

    /// - Parameter modelsFolder: The folder holding ``requiredFiles``
    ///   (``modelsFolder(in:)`` of the models root).
    public init(modelsFolder: URL) {
        self.modelsFolder = modelsFolder
    }

    /// Splits a recording into voice turns.
    ///
    /// Checks run cheapest first: the hint, the audio header, the model files,
    /// then the models themselves. A recording with no speech gives `[]`.
    ///
    /// - Parameters:
    ///   - file: A recorded track.
    ///   - voices: The exact number of voices, an upper bound, or unknown.
    /// - Returns: Turns in time order, clusters numbered from 0 by first appearance.
    /// - Throws: ``VoiceProfilingError``; `CancellationError` when cancelled.
    public func turns(in file: URL, voices: VoiceCount) async throws -> [SpeakerTurn] {
        switch voices {
        case .atMost(let n) where n < 1, .exactly(let n) where n < 1:
            throw VoiceProfilingError.invalidExpectedVoices(n)
        default: break
        }
        let name = file.lastPathComponent
        do {
            let header = try AVAudioFile(forReading: file)
            if header.length == 0 { throw VoiceProfilingError.emptyAudio(file: name) }
        } catch let e as VoiceProfilingError {
            throw e
        } catch {
            throw VoiceProfilingError.unreadableAudio(file: name, reason: error.localizedDescription)
        }
        let missing = Self.missingFiles(in: modelsFolder)
        if !missing.isEmpty { throw VoiceProfilingError.modelMissing(folder: modelsFolder.path, missing: missing) }
        let models = try await loadedModels()
        try Task.checkCancellation()

        let config = Self.configuration(voices: voices)
        let source: DiskBackedAudioSampleSource
        do {
            source = try AudioSourceFactory().makeDiskBackedSource(from: file, targetSampleRate: config.sampleRate).source
        } catch {
            throw VoiceProfilingError.unreadableAudio(file: name, reason: String(describing: error))
        }
        defer { source.cleanup() }
        if source.sampleCount == 0 { throw VoiceProfilingError.emptyAudio(file: name) }

        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: models)
        let segments: [TimedSpeakerSegment]
        do {
            segments = try await manager.process(audioSource: source, audioLoadingSeconds: 0).segments
        } catch OfflineDiarizationError.noSpeechDetected {
            return []
        } catch let e as CancellationError {
            throw e
        } catch {
            throw VoiceProfilingError.diarizationFailed(reason: String(describing: error))
        }
        try Task.checkCancellation()

        let raws = Self.embeddable(segments.map {
            RawTurn(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId)
        }, sampleRate: config.sampleRate)
        if raws.isEmpty { return [] }
        let vectors: [[Float]]
        do {
            vectors = try await manager.embedSpans(audioSource: source, spans: raws.map { $0.start..<$0.end })
        } catch let e as CancellationError {
            throw e
        } catch {
            throw VoiceProfilingError.diarizationFailed(reason: String(describing: error))
        }
        return try Self.turns(from: raws, embeddings: vectors, model: modelID)
    }

    // MARK: Pieces (internal for tests)

    /// One diarised turn before embedding: FluidAudio's speaker id is opaque.
    struct RawTurn: Hashable, Sendable {
        var start: Double
        var end: Double
        var speaker: String
    }

    /// The community pipeline settings with the voice count: an exact count
    /// sets `Clustering.numSpeakers`, an upper bound `Clustering.maxSpeakers`.
    /// Why exact when known: with only a bound the model split one person's
    /// voice in two on real meetings.
    static func configuration(voices: VoiceCount) -> OfflineDiarizerConfig {
        var config = OfflineDiarizerConfig()
        switch voices {
        case .unknown: break
        case .atMost(let n): config.clustering.maxSpeakers = n
        case .exactly(let n): config.clustering.numSpeakers = n
        }
        return config
    }

    /// The turns that cover at least one sample, the way FluidAudio rounds a
    /// span to samples; shorter ones would make `embedSpans` throw.
    static func embeddable(_ raws: [RawTurn], sampleRate: Int) -> [RawTurn] {
        let rate = Double(sampleRate)
        return raws.filter { r in
            r.start.isFinite && r.end.isFinite && r.start >= 0
                && (r.end * rate).rounded() > (r.start * rate).rounded()
        }
    }

    /// Pairs turns with their embeddings, sorts them by time and numbers the
    /// clusters 0, 1, … in order of first appearance.
    static func turns(from raws: [RawTurn], embeddings: [[Float]], model: String) throws -> [SpeakerTurn] {
        guard raws.count == embeddings.count else {
            throw VoiceProfilingError.diarizationFailed(
                reason: "\(embeddings.count) embeddings came back for \(raws.count) turns")
        }
        let paired = zip(raws, embeddings).sorted { a, b in
            (a.0.start, a.0.end, a.0.speaker) < (b.0.start, b.0.end, b.0.speaker)
        }
        var number: [String: Int] = [:]
        return paired.map { raw, vector in
            let cluster = number[raw.speaker] ?? number.count
            number[raw.speaker] = cluster
            return SpeakerTurn(start: raw.start, end: raw.end, cluster: cluster,
                               embedding: VoiceEmbedding(model: model, vector: vector))
        }
    }

    /// FluidAudio keeps its own reader private; this is the same layout:
    /// `tensors.psi.data_base64`, little-endian float32.
    static func loadPsi(from url: URL) throws -> [Double] {
        let name = url.lastPathComponent
        func fail(_ reason: String) -> VoiceProfilingError { .modelLoadFailed(name: name, reason: reason) }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        } catch {
            throw fail(error.localizedDescription)
        }
        guard let root = object as? [String: Any], let tensors = root["tensors"] as? [String: Any],
              let psi = tensors["psi"] as? [String: Any], let base64 = psi["data_base64"] as? String,
              let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
        else { throw fail("it has no tensors.psi.data_base64") }
        let count = data.count / MemoryLayout<Float>.size
        guard count > 0 else { throw fail("the psi tensor is empty") }
        var floats = [Float](repeating: 0, count: count)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return floats.map(Double.init)
    }

    /// Loads the models once. Segmentation, embedding and PLDA run on the
    /// CPU and Neural Engine, leaving the graphics chip to the summarising
    /// model; FBank runs on the CPU, as FluidAudio does.
    private func loadedModels() async throws -> OfflineDiarizerModels {
        if let models { return models }
        let started = Date()
        func load(_ name: String, _ units: MLComputeUnits) async throws -> MLModel {
            let config = MLModelConfiguration()
            config.computeUnits = units
            do {
                return try await MLModel.load(contentsOf: modelsFolder.appendingPathComponent(name), configuration: config)
            } catch {
                throw VoiceProfilingError.modelLoadFailed(name: name, reason: error.localizedDescription)
            }
        }
        let names = ModelNames.OfflineDiarizer.self
        let segmentation = try await load(names.segmentationFile, .cpuAndNeuralEngine)
        let fbank = try await load(names.fbankFile, .cpuOnly)
        let embedding = try await load(names.embeddingFile, .cpuAndNeuralEngine)
        let pldaRho = try await load(names.pldaRhoFile, .cpuAndNeuralEngine)
        let psi = try Self.loadPsi(from: modelsFolder.appendingPathComponent(names.pldaParameters))
        let loaded = OfflineDiarizerModels(segmentationModel: segmentation, fbankModel: fbank,
                                           embeddingModel: embedding, pldaRhoModel: pldaRho, pldaPsi: psi,
                                           compilationDuration: Date().timeIntervalSince(started))
        models = loaded
        return loaded
    }
}
