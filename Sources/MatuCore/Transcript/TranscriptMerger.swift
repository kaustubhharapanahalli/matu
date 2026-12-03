import Foundation

/// Which recorded track a segment came from. Used in errors so a bad segment
/// can be found in its source file.
public enum TranscriptTrack: String, Codable, Sendable {
    /// The microphone: the user in a call, the whole room in person.
    case mic
    /// The call's system audio: everyone else.
    case system
}

/// Data-contract violations found in transcript input.
public enum TranscriptError: Error, Equatable, Sendable {
    /// Why a segment breaks the segment contract.
    public enum Reason: String, Codable, Sendable {
        /// `start` or `end` is NaN or infinite.
        case nonFiniteTime
        /// `end < start`.
        case endBeforeStart
        /// `start < 0`: times are seconds from the start of the meeting.
        case negativeStart
    }

    /// Segment `index` of `track` (in the caller's order) violates the contract.
    case invalidSegment(track: TranscriptTrack, index: Int, reason: Reason)
    /// A `MergeOptions` value is out of range; the message names the field.
    case invalidOptions(String)
    /// The notes-alignment window is not a finite positive number.
    case invalidWindow
    /// Note `index` has a time that is NaN, infinite or negative.
    case invalidNoteTime(index: Int)
}

/// Tuning for ``TranscriptMerger``'s echo removal.
public struct MergeOptions: Hashable, Sendable {
    /// Seconds by which a mic segment and a system segment may miss each other
    /// and still count as overlapping. Covers the delay between the call audio
    /// playing and the microphone hearing it, plus recogniser timing jitter.
    /// Must be finite and ≥ 0.
    public var echoTimeTolerance: Double
    /// Fraction of the mic segment's words, in order, that must appear in the
    /// overlapping call audio for the mic segment to be dropped as echo.
    /// Must be in `(0, 1]`.
    public var echoSimilarityThreshold: Double
    /// Mic segments with fewer words than this are never dropped: a short
    /// "yeah" is as likely to be the user as an echo, and losing the user's
    /// words is worse than a duplicate. Must be ≥ 1.
    public var echoMinimumTokens: Int

    /// Creates merge options.
    ///
    /// - Parameters:
    ///   - echoTimeTolerance: Overlap tolerance in seconds (default 1.5).
    ///   - echoSimilarityThreshold: Echo similarity threshold (default 0.8).
    ///   - echoMinimumTokens: Shortest mic segment, in words, that may be
    ///     dropped as echo (default 3).
    public init(echoTimeTolerance: Double = 1.5,
                echoSimilarityThreshold: Double = 0.8,
                echoMinimumTokens: Int = 3) {
        self.echoTimeTolerance = echoTimeTolerance
        self.echoSimilarityThreshold = echoSimilarityThreshold
        self.echoMinimumTokens = echoMinimumTokens
    }
}

/// Merges the microphone and system-audio transcripts of one meeting into a
/// single time-ordered transcript, removing microphone echo of the call.
public enum TranscriptMerger {
    /// Merges two tracks into one transcript, ordered by start time.
    ///
    /// Steps: trim each segment's text and drop empty ones; drop mic segments
    /// that are echo of overlapping call audio; sort with a total, stable
    /// order (start, then system before mic, then end, then text, then input
    /// position). System segments are never dropped. Speakers are not changed,
    /// so in-person `.room` segments pass through untouched.
    ///
    /// This function does not check the segment contract. Segments with
    /// non-finite or reversed times are kept (never silently dropped), are not
    /// used for echo matching, and sort deterministically by IEEE total order.
    /// Input from outside the core (a transcriber, a file) should go through
    /// ``validated(mic:system:options:)`` instead.
    ///
    /// - Parameters:
    ///   - mic: Segments from the microphone track.
    ///   - system: Segments from the system-audio track; empty in person.
    ///   - options: Echo-removal tuning.
    /// - Returns: The merged transcript.
    public static func merge(mic: [TranscriptSegment],
                             system: [TranscriptSegment],
                             options: MergeOptions = .init()) -> [TranscriptSegment] {
        let cleanSystem = clean(system)
        let cleanMic = clean(mic)

        let sortedSystem = sortIndexed(cleanSystem.map { Keyed(segment: $0.segment, source: 0, index: $0.index) })
        let systemTokens = sortedSystem.map { tokens($0.segment.text) }

        var kept: [Keyed] = sortedSystem
        for item in cleanMic {
            if !isEcho(item.segment, system: sortedSystem, systemTokens: systemTokens, options: options) {
                kept.append(Keyed(segment: item.segment, source: 1, index: item.index))
            }
        }
        return sortIndexed(kept).map(\.segment)
    }

    /// Checks both tracks and the options, then merges.
    ///
    /// - Parameters:
    ///   - mic: Segments from the microphone track.
    ///   - system: Segments from the system-audio track; empty in person.
    ///   - options: Echo-removal tuning.
    /// - Returns: The same result as ``merge(mic:system:options:)``.
    /// - Throws: `TranscriptError.invalidSegment` for the first segment (mic
    ///   track first, in input order) with a non-finite time, a negative start
    ///   or `end < start`; `TranscriptError.invalidOptions` for options out of
    ///   range. Empty-text segments are checked too.
    public static func validated(mic: [TranscriptSegment],
                                 system: [TranscriptSegment],
                                 options: MergeOptions = .init()) throws -> [TranscriptSegment] {
        try validate(mic: mic, system: system, options: options)
        return merge(mic: mic, system: system, options: options)
    }

    /// Checks both tracks and the options without merging.
    ///
    /// - Parameters:
    ///   - mic: Segments from the microphone track.
    ///   - system: Segments from the system-audio track.
    ///   - options: Echo-removal tuning.
    /// - Throws: See ``validated(mic:system:options:)``.
    public static func validate(mic: [TranscriptSegment],
                                system: [TranscriptSegment],
                                options: MergeOptions = .init()) throws {
        guard options.echoTimeTolerance.isFinite, options.echoTimeTolerance >= 0 else {
            throw TranscriptError.invalidOptions("echoTimeTolerance must be finite and >= 0")
        }
        guard options.echoSimilarityThreshold.isFinite,
              options.echoSimilarityThreshold > 0, options.echoSimilarityThreshold <= 1 else {
            throw TranscriptError.invalidOptions("echoSimilarityThreshold must be in (0, 1]")
        }
        guard options.echoMinimumTokens >= 1 else {
            throw TranscriptError.invalidOptions("echoMinimumTokens must be >= 1")
        }
        for (track, segments) in [(TranscriptTrack.mic, mic), (.system, system)] {
            for (index, s) in segments.enumerated() {
                if let reason = contractViolation(s) {
                    throw TranscriptError.invalidSegment(track: track, index: index, reason: reason)
                }
            }
        }
    }

    // MARK: - Internals

    static func contractViolation(_ s: TranscriptSegment) -> TranscriptError.Reason? {
        if !s.start.isFinite || !s.end.isFinite { return .nonFiniteTime }
        if s.start < 0 { return .negativeStart }
        if s.end < s.start { return .endBeforeStart }
        return nil
    }

    private struct Keyed {
        var segment: TranscriptSegment
        /// 0 = system, 1 = mic: system sorts first on equal start.
        var source: Int
        var index: Int
    }

    private static func clean(_ segments: [TranscriptSegment]) -> [(segment: TranscriptSegment, index: Int)] {
        segments.enumerated().compactMap { index, s in
            let text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            var copy = s
            copy.text = text
            return (copy, index)
        }
    }

    private static func sortIndexed(_ items: [Keyed]) -> [Keyed] {
        items.sorted { a, b in
            if let c = totalCompare(a.segment.start, b.segment.start), c != 0 { return c < 0 }
            if a.source != b.source { return a.source < b.source }
            if let c = totalCompare(a.segment.end, b.segment.end), c != 0 { return c < 0 }
            if a.segment.text != b.segment.text { return a.segment.text < b.segment.text }
            return a.index < b.index
        }
    }

    /// IEEE 754 total order, so NaN never breaks the sort's strict weak order.
    private static func totalCompare(_ a: Double, _ b: Double) -> Int? {
        let ab = a.isTotallyOrdered(belowOrEqualTo: b)
        let ba = b.isTotallyOrdered(belowOrEqualTo: a)
        if ab && ba { return 0 }
        return ab ? -1 : 1
    }

    private static func isEcho(_ m: TranscriptSegment,
                               system: [Keyed],
                               systemTokens: [[String]],
                               options: MergeOptions) -> Bool {
        guard contractViolation(m) == nil else { return false }
        let micTokens = tokens(m.text)
        guard micTokens.count >= options.echoMinimumTokens else { return false }
        let tol = options.echoTimeTolerance
        var reference: [String] = []
        for (i, s) in system.enumerated() {
            let seg = s.segment
            guard contractViolation(seg) == nil else { continue }
            if seg.start <= m.end + tol && m.start <= seg.end + tol {
                reference += systemTokens[i]
            }
        }
        guard !reference.isEmpty else { return false }
        return orderedCoverage(micTokens, in: reference) >= options.echoSimilarityThreshold
    }

    /// Fraction of `candidate`'s tokens that appear, in order, in `text`:
    /// the longest common subsequence over `tokens(candidate).count`.
    /// Order-aware so that the same words rearranged are not taken as echo.
    static func similarity(_ candidate: String, _ text: String) -> Double {
        orderedCoverage(tokens(candidate), in: tokens(text))
    }

    private static func orderedCoverage(_ a: [String], in b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: b.count + 1)
        var cur = prev
        for x in a {
            for (j, y) in b.enumerated() {
                cur[j + 1] = x == y ? prev[j] + 1 : max(prev[j + 1], cur[j])
            }
            swap(&prev, &cur)
        }
        return Double(prev[b.count]) / Double(a.count)
    }

    /// Normalised words: case- and diacritic-folded, split on anything that is
    /// not a letter, digit or apostrophe; curly apostrophes become straight.
    static func tokens(_ s: String) -> [String] {
        let folded = s.replacingOccurrences(of: "\u{2019}", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var out: [String] = []
        var current = ""
        func flush() {
            let t = current.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            if !t.isEmpty { out.append(t) }
            current = ""
        }
        for ch in folded {
            if ch.isLetter || ch.isNumber || ch == "'" {
                current.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return out
    }
}
