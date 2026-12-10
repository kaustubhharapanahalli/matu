import Foundation
import MatuCore

/// One timed piece of a recognised result: a run of the result's
/// `AttributedString` that carries an `audioTimeRange`. Usually a word with
/// its leading space.
public struct TimedToken: Equatable, Sendable {
    /// The token text, including any leading space.
    public var text: String
    /// Seconds from the start of the file.
    public var start: Double
    /// End time, in seconds from the start of the file.
    public var end: Double

    /// - Parameters:
    ///   - text: The token text, including any leading space.
    ///   - start: Start time in seconds.
    ///   - end: End time in seconds.
    public init(_ text: String, _ start: Double, _ end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// One finalized speech result, reduced to plain values so the mapping to
/// segments can be tested without the Speech framework.
public struct RecognizedResult: Equatable, Sendable {
    /// The recognised text of the whole result.
    public var text: String
    /// The result's time range, in seconds from the start of the file.
    public var start: Double
    /// End of the result's time range, in seconds from the start of the file.
    public var end: Double
    /// Word timings, when the recogniser supplied them. May be empty.
    public var tokens: [TimedToken]

    /// - Parameters:
    ///   - text: The recognised text.
    ///   - start: Start time in seconds.
    ///   - end: End time in seconds.
    ///   - tokens: Word timings, or empty.
    public init(text: String, start: Double, end: Double, tokens: [TimedToken] = []) {
        self.text = text
        self.start = start
        self.end = end
        self.tokens = tokens
    }
}

/// Limits for shaping segments. Defaults suit reading a transcript and
/// aligning notes: a segment is at most about two spoken sentences long.
public struct SegmentPolicy: Equatable, Sendable {
    /// Results longer than this (seconds) are split at sentence ends, when
    /// word timings allow. Merging never produces a segment longer than this.
    public var maxDuration: Double
    /// Fragments shorter than this (seconds) are merged into a neighbour.
    public var minDuration: Double
    /// A fragment is merged only if the silence between it and the neighbour
    /// is at most this many seconds.
    public var maxMergeGap: Double

    /// - Parameters:
    ///   - maxDuration: Split threshold and merge cap, seconds.
    ///   - minDuration: Merge threshold, seconds.
    ///   - maxMergeGap: Largest gap bridged by a merge, seconds.
    public init(maxDuration: Double = 15, minDuration: Double = 1, maxMergeGap: Double = 1) {
        self.maxDuration = maxDuration
        self.minDuration = minDuration
        self.maxMergeGap = maxMergeGap
    }
}

/// Turns finalized speech results into transcript segments. Pure.
public enum TranscriptSegmentBuilder {
    private struct Piece {
        var text: String
        var start: Double
        var end: Double
        /// Which stretch between speaker changes the piece belongs to.
        var turn: Int = 0
        var duration: Double { end - start }
    }

    /// Maps results to segments.
    ///
    /// Steps: sort by time; drop blank results; split results longer than
    /// `policy.maxDuration` at sentence ends (`.`, `?`, `!`, `…`) using word
    /// timings (a result without timings is never cut); merge fragments
    /// shorter than `policy.minDuration` into the previous segment (or the
    /// next one, for a short first fragment) when the gap is small and the
    /// merge stays within `maxDuration`; collapse whitespace; clamp times so
    /// `0 ≤ start ≤ end`. Text is never dropped by merging.
    ///
    /// Speaker changes (`splitAt`) come from the voice model. A result with
    /// word timings is cut at each change inside it, each word going to the
    /// side its middle falls on; a result without timings is never cut blind.
    /// Pieces on either side of a change are never merged. Why: the
    /// recogniser runs one result across two people when one answers the
    /// other quickly, and a line can only carry one speaker's name.
    ///
    /// - Parameters:
    ///   - results: Finalized results, in any order.
    ///   - speaker: The label for every segment (the track's speaker).
    ///   - policy: Split and merge limits.
    ///   - splitAt: Times, in seconds, where the speaker changes; any order.
    /// - Returns: Segments in time order.
    public static func segments(from results: [RecognizedResult], speaker: Speaker,
                                policy: SegmentPolicy = SegmentPolicy(),
                                splitAt: [Double] = []) -> [TranscriptSegment] {
        let changes = Array(Set(splitAt.filter(\.isFinite))).sorted()
        func turn(at t: Double) -> Int { changes.prefix { $0 <= t }.count }
        let ordered = results.enumerated().sorted {
            ($0.element.start, $0.element.end, $0.offset) < ($1.element.start, $1.element.end, $1.offset)
        }.map(\.element)

        var pieces: [Piece] = []
        for result in ordered {
            let text = normalize(result.text)
            guard !text.isEmpty else { continue }
            let groups = groupByTurn(result.tokens, turn: turn)
            if groups.count > 1 {
                for (t, tokens) in groups {
                    let long = (tokens.last?.end ?? 0) - (tokens.first?.start ?? 0) > policy.maxDuration
                    var parts = long ? split(tokens) : split(tokens, atSentences: false)
                    for i in parts.indices { parts[i].turn = t }
                    pieces += parts
                }
            } else if result.end - result.start > policy.maxDuration, !result.tokens.isEmpty {
                pieces += split(result.tokens).map { var p = $0; p.turn = groups.first?.0 ?? 0; return p }
            } else {
                let t = groups.first?.0 ?? turn(at: (result.start + result.end) / 2)
                pieces.append(Piece(text: text, start: result.start, end: result.end, turn: t))
            }
        }

        var merged: [Piece] = []
        for piece in pieces {
            if var last = merged.last, piece.turn == last.turn,
               piece.duration < policy.minDuration || last.duration < policy.minDuration,
               piece.start - last.end <= policy.maxMergeGap,
               max(piece.end, last.end) - last.start <= policy.maxDuration {
                last.text += " " + piece.text
                last.end = max(last.end, piece.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(piece)
            }
        }

        return merged.map { p in
            let start = max(0, p.start)
            return TranscriptSegment(start: start, end: max(start, p.end), speaker: speaker, text: p.text)
        }
    }

    /// Tokens in runs of the same turn, each word placed by its middle.
    private static func groupByTurn(_ tokens: [TimedToken], turn: (Double) -> Int) -> [(Int, [TimedToken])] {
        var out: [(Int, [TimedToken])] = []
        for token in tokens {
            let t = turn((token.start + token.end) / 2)
            if let last = out.last, last.0 == t { out[out.count - 1].1.append(token) } else { out.append((t, [token])) }
        }
        return out
    }

    private static func split(_ tokens: [TimedToken], atSentences: Bool = true) -> [Piece] {
        var out: [Piece] = []
        var current: [TimedToken] = []
        func flush() {
            defer { current = [] }
            guard let first = current.first, let last = current.last else { return }
            let text = normalize(current.map(\.text).joined())
            guard !text.isEmpty else { return }
            out.append(Piece(text: text, start: first.start, end: last.end))
        }
        for token in tokens {
            current.append(token)
            if atSentences, endsSentence(token.text) { flush() }
        }
        flush()
        return out
    }

    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return ".?!…".contains(last)
    }

    private static func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
