import Foundation
import Testing
@testable import MatuCore

/// Tests for chunking.
@Suite("TranscriptChunker")
struct TranscriptChunkerTests {
    /// `count` segments, 10 s apart, each with `words` words of text.
    static func segments(_ count: Int, words: Int = 10) -> [TranscriptSegment] {
        // Split into typed steps: Swift 6.3 cannot type-check this as one
        // expression in reasonable time.
        (0..<count).map { (i: Int) -> TranscriptSegment in
            let start = Double(i * 10)
            let speaker: Speaker = i.isMultiple(of: 2) ? .me : .others
            let text = [String](repeating: "word\(i)", count: words).joined(separator: " ")
            return TranscriptSegment(start: start, end: start + 9, speaker: speaker, text: text)
        }
    }

    @Test("token estimate is the rendered line's character count divided by 4, rounded up")
    func tokenEstimate() {
        let seg = TranscriptSegment(start: 5, end: 6, speaker: .me, text: "hello")
        // "[00:05] Me: hello" is 17 characters → 5 tokens.
        #expect(TranscriptChunker.estimatedTokens(seg) == 5)
        #expect(TranscriptChunker.estimatedTokens(text: "") == 0)
        #expect(TranscriptChunker.estimatedTokens(text: "abcd") == 1)
        #expect(TranscriptChunker.estimatedTokens(text: "abcde") == 2)
    }

    @Test("no segments gives no chunks")
    func empty() {
        #expect(TranscriptChunker.chunks([], maxTokens: 100, overlapSegments: 2).isEmpty)
    }

    @Test("a transcript within budget is one chunk, unchanged")
    func fitsInOne() {
        let segs = Self.segments(5)
        #expect(TranscriptChunker.chunks(segs, maxTokens: 100_000, overlapSegments: 2) == [segs])
    }

    @Test("a segment bigger than the budget gets its own chunk, untruncated")
    func oversizedSegment() {
        var segs = Self.segments(4, words: 2)
        segs[2].text = String(repeating: "x", count: 4000)
        let chunks = TranscriptChunker.chunks(segs, maxTokens: 50, overlapSegments: 0)
        #expect(chunks.contains([segs[2]]))
        #expect(chunks.flatMap { $0 }.contains { $0.text.count == 4000 })
    }

    @Test("consecutive chunks share the requested number of overlap segments")
    func overlap() {
        let segs = Self.segments(20)
        let chunks = TranscriptChunker.chunks(segs, maxTokens: 150, overlapSegments: 2)
        #expect(chunks.count > 2)
        for k in 1..<chunks.count {
            #expect(Array(chunks[k].prefix(2)) == Array(chunks[k - 1].suffix(2)))
        }
    }

    @Test("every multi-segment chunk fits the budget")
    func withinBudget() {
        let segs = Self.segments(30)
        for chunk in TranscriptChunker.chunks(segs, maxTokens: 120, overlapSegments: 1) where chunk.count > 1 {
            #expect(chunk.map(TranscriptChunker.estimatedTokens).reduce(0, +) <= 120)
        }
    }

    @Test("property: every segment is in some chunk, in order, and chunking ends",
          arguments: [1, 2, 7, 30, 61], [0, 1, 2, 5])
    func coverage(count: Int, overlap: Int) {
        let segs = Self.segments(count, words: 1 + count % 7)
        for budget in [-5, 0, 1, 10, 25, 40, 80, 200, 10_000] {
            let chunks = TranscriptChunker.chunks(segs, maxTokens: budget, overlapSegments: overlap)
            #expect(!chunks.isEmpty && chunks.allSatisfy { !$0.isEmpty })
            guard !chunks.isEmpty else { continue }
            #expect(chunks.count <= count)
            // Chunks are contiguous runs of the input: dropping overlaps rebuilds it exactly.
            var rebuilt: [TranscriptSegment] = chunks[0]
            for k in 1..<chunks.count {
                let c = chunks[k]
                guard let firstNew = c.firstIndex(where: { seg in !rebuilt.contains(seg) }) else {
                    Issue.record("chunk \(k) adds nothing (count \(count), budget \(budget), overlap \(overlap))")
                    continue
                }
                rebuilt.append(contentsOf: c[firstNew...])
            }
            #expect(rebuilt == segs, "count \(count), budget \(budget), overlap \(overlap)")
        }
    }

    @Test("same input gives identical chunks")
    func deterministic() {
        let segs = Self.segments(40)
        #expect(TranscriptChunker.chunks(segs, maxTokens: 90, overlapSegments: 2)
            == TranscriptChunker.chunks(segs, maxTokens: 90, overlapSegments: 2))
    }
}
