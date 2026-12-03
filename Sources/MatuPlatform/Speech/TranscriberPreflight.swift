import Foundation
import MatuCore

/// Whether the on-device speech model for a language is on this Mac.
/// Mirrors `Speech.AssetInventory.Status` as a plain value for the app and tests.
public enum SpeechAssetState: String, Equatable, Sendable {
    /// The language cannot be transcribed on this Mac.
    case unsupported
    /// The language is supported but its model is not downloaded.
    case supported
    /// The model is being downloaded.
    case downloading
    /// Ready to transcribe.
    case installed
}

/// The decision made before any audio is analysed. Pure.
enum TranscriberPreflight {
    /// - Parameters:
    ///   - requested: The language the user chose.
    ///   - resolved: What `SpeechTranscriber.supportedLocale(equivalentTo:)`
    ///     returned for it, or `nil`.
    ///   - state: The model's install state for `resolved`.
    /// - Returns: The locale to transcribe with.
    /// - Throws: `TranscriptionError.unsupportedLocale` when nothing matches or
    ///   the match is a different language (never fall back to another
    ///   language); `TranscriptionError.modelNotInstalled` when the model is
    ///   not downloaded yet (including while downloading).
    static func check(requested: Locale, resolved: Locale?, state: SpeechAssetState) throws -> Locale {
        let id = requested.identifier
        guard let resolved,
              resolved.language.languageCode == requested.language.languageCode
        else { throw TranscriptionError.unsupportedLocale(localeIdentifier: id) }
        switch state {
        case .installed: return resolved
        case .supported, .downloading: throw TranscriptionError.modelNotInstalled(localeIdentifier: id)
        case .unsupported: throw TranscriptionError.unsupportedLocale(localeIdentifier: id)
        }
    }
}

extension TimedToken {
    /// Builds tokens from the runs of a result's attributed text.
    ///
    /// Runs without a time range (typically spaces and punctuation) are not
    /// dropped: their text is prepended to the next timed token, or appended
    /// to the last one at the end, so joining the tokens gives back the text.
    /// - Parameters:
    ///   - runs: Each run's text and, when present, its time range in seconds.
    /// - Returns: Timed tokens; empty when no run has a time range.
    static func tokens(fromRuns runs: [(text: String, start: Double?, end: Double?)]) -> [TimedToken] {
        var out: [TimedToken] = []
        var pending = ""
        for run in runs {
            if let start = run.start, let end = run.end {
                out.append(TimedToken(pending + run.text, start, end))
                pending = ""
            } else {
                pending += run.text
            }
        }
        if !pending.isEmpty, !out.isEmpty { out[out.count - 1].text += pending }
        return out
    }
}
