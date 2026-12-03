import Foundation

/// Splits a transcript into pieces that each fit a model's context window.
///
/// Token counts are *estimates*: one token per 4 characters of the line as it
/// is shown to the model (`[mm:ss] Me: text`), rounded up. That ratio is the
/// usual rule of thumb for English with BPE tokenizers; it is deliberately not
/// a real tokenizer, so callers leave headroom (see `Summarizer`).
///
/// Nothing is ever dropped or truncated: a segment larger than the budget gets
/// a chunk of its own, and every input segment appears in at least one chunk.
public enum TranscriptChunker {
    /// Estimated tokens for a piece of text: `ceil(characters / 4)`.
    ///
    /// - Parameter text: Any text.
    /// - Returns: The estimate; 0 for an empty string.
    public static func estimatedTokens(text: String) -> Int {
        (text.count + 3) / 4
    }

    /// Estimated tokens for one segment as rendered to the model.
    ///
    /// - Parameter segment: A transcript segment.
    /// - Returns: The estimate for `PromptBuilder.transcriptLine(segment)`.
    public static func estimatedTokens(_ segment: TranscriptSegment) -> Int {
        estimatedTokens(text: PromptBuilder.transcriptLine(segment))
    }

    /// Greedily packs consecutive segments into chunks of at most `maxTokens`.
    ///
    /// Each chunk after the first starts with up to `overlapSegments` segments
    /// from the end of the previous one, so a point made across a boundary is
    /// seen whole at least once. The overlap shrinks when keeping all of it
    /// would leave no room for a new segment, so every chunk adds at least one
    /// segment and chunking always ends.
    ///
    /// - Parameters:
    ///   - segments: The transcript, in time order.
    ///   - maxTokens: Budget per chunk (estimated). Values below 1 act as 1,
    ///     which puts every segment in its own chunk.
    ///   - overlapSegments: Segments repeated between neighbouring chunks.
    ///     Negative values act as 0.
    /// - Returns: Non-empty chunks covering every segment in order; empty when
    ///   `segments` is empty. A single segment over budget is its own chunk.
    public static func chunks(_ segments: [TranscriptSegment], maxTokens: Int,
                              overlapSegments: Int) -> [[TranscriptSegment]] {
        chunkRanges(costs: segments.map(estimatedTokens), maxTokens: maxTokens, overlapSegments: overlapSegments)
            .map { Array(segments[$0]) }
    }

    /// The chunking of ``chunks(_:maxTokens:overlapSegments:)`` on token
    /// costs alone, so lines with persona names can be chunked by their own
    /// length.
    /// - Parameters:
    ///   - costs: Estimated tokens per line.
    ///   - maxTokens: Most tokens per chunk; a longer single line is its own chunk.
    ///   - overlapSegments: Lines repeated at the start of the next chunk.
    /// - Returns: Index ranges into `costs`, in order, covering every index.
    public static func chunkRanges(costs: [Int], maxTokens: Int, overlapSegments: Int) -> [Range<Int>] {
        guard !costs.isEmpty else { return [] }
        let budget = max(1, maxTokens)
        let overlap = max(0, overlapSegments)
        let cost = costs

        var result: [Range<Int>] = []
        var start = 0
        while true {
            // Always take the first segment, then as many more as fit.
            var end = start + 1
            var used = cost[start]
            while end < cost.count, used + cost[end] <= budget {
                used += cost[end]
                end += 1
            }
            result.append(start..<end)
            if end == cost.count { return result }

            // Overlap: back up, but keep room for at least segment `end`.
            var next = max(start + 1, end - overlap)
            while next < end, cost[next..<end].reduce(0, +) + cost[end] > budget {
                next += 1
            }
            start = next
        }
    }
}
