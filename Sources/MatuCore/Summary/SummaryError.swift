import Foundation

/// Why a summary could not be produced. Every case is a refusal: Matu never
/// saves a partial or invented summary in place of one of these.
public enum SummaryError: Error, Equatable, Sendable {
    /// The transcript has no words (no segments, or only whitespace). The model
    /// is not called.
    case noSpeech
    /// The model's answer held no parseable JSON object of the documented
    /// shape. The associated text says what was wrong.
    case invalidJSON(String)
    /// A section the template requires is absent (an empty one is fine).
    case missingSection(String)
    /// A section title that is not in the template.
    case unexpectedSection(String)
    /// The same section title appears more than once.
    case duplicateSection(String)
    /// An item's `time` is not `mm:ss` / `h:mm:ss` text.
    case invalidTime(String)
    /// An item's time lies outside `0...duration` seconds.
    case timeOutOfRange(String, duration: Double)
    /// A `filled_notes` entry points at a note that does not exist.
    case noteIndexOutOfRange(Int, noteCount: Int)
    /// Two `filled_notes` entries point at the same note.
    case duplicateNoteIndex(Int)
    /// The context window cannot hold the request: the prompt without any
    /// transcript, or the combined per-part notes, needs more than
    /// `contextTokens` allows. Nothing is truncated to make it fit.
    case contextTooSmall(contextTokens: Int, needed: Int)
    /// The model failed validation twice (first answer, then one corrected
    /// retry). `raw` is the second answer, kept so it can be shown or saved.
    case invalidOutput(raw: String)
}

extension SummaryError: CustomStringConvertible {
    /// A one-line reason, also sent to the model in the correction message.
    public var description: String {
        switch self {
        case .noSpeech:
            return "No speech found in the transcript."
        case .invalidJSON(let why):
            return "The answer was not a valid JSON object of the required shape (\(why))."
        case .missingSection(let t):
            return "The section \"\(t)\" is missing; every required section must be present, with \"items\": [] if empty."
        case .unexpectedSection(let t):
            return "The section \"\(t)\" is not one of the required section titles."
        case .duplicateSection(let t):
            return "The section \"\(t)\" appears more than once."
        case .invalidTime(let t):
            return "The time \"\(t)\" is not in mm:ss or h:mm:ss form."
        case .timeOutOfRange(let t, let d):
            return "The time \"\(t)\" is outside the meeting, which runs from 00:00 to \(SummaryTimestamp.format(d))."
        case .noteIndexOutOfRange(let i, let n):
            return "filled_notes index \(i) does not exist; valid indexes are 0 to \(n - 1)."
        case .duplicateNoteIndex(let i):
            return "filled_notes index \(i) appears more than once."
        case .contextTooSmall(let have, let need):
            return "The model's context of \(have) tokens is too small; this request needs about \(need)."
        case .invalidOutput:
            return "The model's answer failed validation twice."
        }
    }
}
