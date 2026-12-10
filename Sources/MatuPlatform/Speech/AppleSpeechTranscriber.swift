import AVFAudio
import CoreMedia
import Foundation
import MatuCore
import Speech

/// Transcribes one recorded track on the device with Apple's
/// `SpeechAnalyzer` and `SpeechTranscriber` (macOS 26).
///
/// Only finalized results are used. Each result's word timings (the
/// `audioTimeRange` attribute of its text) let long results be split at
/// sentence ends; see `TranscriptSegmentBuilder`. Audio never leaves the Mac.
public struct AppleSpeechTranscriber: SpeechTranscribing {
    /// Split and merge limits applied to the recogniser's results.
    public var policy: SegmentPolicy

    /// - Parameters:
    ///   - policy: Split and merge limits. The defaults suit meeting notes.
    public init(policy: SegmentPolicy = SegmentPolicy()) {
        self.policy = policy
    }

    /// Transcribes `file`, labelling every segment with `speaker`.
    ///
    /// Order of checks: the file must open as audio; a file with no frames
    /// gives `[]` without consulting the speech model; the language must be
    /// supported and its model installed. Another language is never used.
    ///
    /// - Parameters:
    ///   - file: A track written by the recorder or by `AudioImport`.
    ///   - speaker: The label for every segment.
    ///   - locale: The meeting's language.
    ///   - splitAt: Where the speaker changes; see ``TranscriptSegmentBuilder``.
    /// - Returns: Segments in time order, in seconds from the start of `file`.
    /// - Throws: `TranscriptionError.unreadableAudio`,
    ///   `.unsupportedLocale` or `.modelNotInstalled`; errors from the
    ///   analyzer are passed on otherwise.
    public func transcribe(file: URL, speaker: Speaker, locale: Locale,
                           splitAt: [Double]) async throws -> [TranscriptSegment] {
        let audio: AVAudioFile
        do {
            audio = try AVAudioFile(forReading: file)
        } catch {
            throw TranscriptionError.unreadableAudio("\(file.lastPathComponent): \(error.localizedDescription)")
        }
        guard audio.length > 0 else { return [] }

        let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        let module = SpeechTranscriber(locale: resolved ?? locale, transcriptionOptions: [],
                                       reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let resolved { await Self.claimInstalledModel(resolved) }
        let state: SpeechAssetState = resolved == nil
            ? .unsupported
            : SpeechAssetState(await AssetInventory.status(forModules: [module]))
        _ = try TranscriberPreflight.check(requested: locale, resolved: resolved, state: state)

        let analyzer = SpeechAnalyzer(modules: [module])
        async let collected: [RecognizedResult] = Self.finalResults(of: module)
        do {
            if let last = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let results = try await collected
            return TranscriptSegmentBuilder.segments(from: results, speaker: speaker, policy: policy, splitAt: splitAt)
        } catch {
            await analyzer.cancelAndFinishNow()
            throw Self.mapped(error, locale: locale)
        }
    }

    /// The install state of the speech model for `locale`.
    /// - Parameters:
    ///   - locale: The language to check.
    /// - Returns: `.unsupported` when no equivalent locale is supported.
    public static func modelStatus(for locale: Locale) async -> SpeechAssetState {
        guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              resolved.language.languageCode == locale.language.languageCode
        else { return .unsupported }
        await claimInstalledModel(resolved)
        let module = SpeechTranscriber(locale: resolved, transcriptionOptions: [],
                                       reportingOptions: [], attributeOptions: [.audioTimeRange])
        return SpeechAssetState(await AssetInventory.status(forModules: [module]))
    }

    /// Downloads and installs the speech model for `locale`. Does nothing
    /// when it is already installed. The app must call this only after the
    /// user agreed to the download.
    /// - Parameters:
    ///   - locale: The language whose model to install.
    /// - Throws: `TranscriptionError.unsupportedLocale` when the language
    ///   cannot be transcribed; errors from the download otherwise.
    public static func installModel(for locale: Locale) async throws {
        guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              resolved.language.languageCode == locale.language.languageCode
        else { throw TranscriptionError.unsupportedLocale(localeIdentifier: locale.identifier) }
        let module = SpeechTranscriber(locale: resolved, transcriptionOptions: [],
                                       reportingOptions: [], attributeOptions: [.audioTimeRange])
        await claimInstalledModel(resolved)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }

    /// Reserves `locale` for this app when its model is already on the Mac.
    ///
    /// Why: speech models are shared system-wide, but each app must reserve a
    /// language before using it. Until then `AssetInventory.status` reports
    /// `.supported` (not installed) even though nothing needs downloading,
    /// and transcription fails with `modelNotInstalled`. Reserving an
    /// installed language downloads nothing, so it needs no consent; a
    /// language that is not on the Mac is left alone (the download stays
    /// user-triggered). Reservations are limited
    /// (`AssetInventory.maximumReservedLocales`); a refused reservation is
    /// not an error here, and the status check that follows reports it.
    static func claimInstalledModel(_ locale: Locale) async {
        let onMac = await SpeechTranscriber.installedLocales
        guard onMac.contains(where: { $0.identifier == locale.identifier }) else { return }
        let reserved = await AssetInventory.reservedLocales
        guard !reserved.contains(where: { $0.identifier == locale.identifier }) else { return }
        _ = try? await AssetInventory.reserve(locale: locale)
    }

    private static func finalResults(of module: SpeechTranscriber) async throws -> [RecognizedResult] {
        var out: [RecognizedResult] = []
        for try await result in module.results where result.isFinal {
            out.append(recognized(result))
        }
        return out
    }

    private static func recognized(_ result: SpeechTranscriber.Result) -> RecognizedResult {
        let text = result.text
        var runs: [(text: String, start: Double?, end: Double?)] = []
        for run in text.runs {
            let piece = String(text[run.range].characters)
            if let range = run.audioTimeRange, range.start.isNumeric, range.end.isNumeric {
                runs.append((piece, range.start.seconds, range.end.seconds))
            } else {
                runs.append((piece, nil, nil))
            }
        }
        let start = result.range.start.isNumeric ? result.range.start.seconds : 0
        let end = result.range.end.isNumeric ? result.range.end.seconds : start
        return RecognizedResult(text: String(text.characters), start: start, end: end,
                                tokens: TimedToken.tokens(fromRuns: runs))
    }

    private static func mapped(_ error: Error, locale: Locale) -> Error {
        if let e = error as? SFSpeechError,
           e.code == .noModel || e.code == .assetLocaleNotAllocated {
            return TranscriptionError.modelNotInstalled(localeIdentifier: locale.identifier)
        }
        if let e = error as? SFSpeechError, e.code == .audioReadFailed || e.code == .incompatibleAudioFormats {
            return TranscriptionError.unreadableAudio(e.localizedDescription)
        }
        return error
    }
}

extension SpeechAssetState {
    init(_ status: AssetInventory.Status) {
        switch status {
        case .unsupported: self = .unsupported
        case .supported: self = .supported
        case .downloading: self = .downloading
        case .installed: self = .installed
        @unknown default: self = .unsupported
        }
    }
}
