import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Tests for the result-to-segment mapping of the Transcriber block
///. Inputs are built by hand, so no speech model
/// is needed.
@Suite("TranscriptSegmentBuilder")
struct TranscriptSegmentBuilderTests {
    private func build(_ r: [RecognizedResult], _ policy: SegmentPolicy = SegmentPolicy()) -> [TranscriptSegment] {
        TranscriptSegmentBuilder.segments(from: r, speaker: .me, policy: policy)
    }

    /// Tokens like SpeechTranscriber runs: words with leading spaces.
    private func tokens(_ words: [String], from start: Double, step: Double = 0.5) -> [TimedToken] {
        words.enumerated().map { i, w in
            TimedToken(i == 0 ? w : " " + w, start + Double(i) * step, start + Double(i + 1) * step)
        }
    }

    @Test("No results gives no segments")
    func empty() { #expect(build([]).isEmpty) }

    @Test("One result becomes one segment with its range, speaker and trimmed text")
    func one() {
        let s = build([RecognizedResult(text: "  Hello there.  ", start: 1, end: 3)])
        #expect(s == [TranscriptSegment(start: 1, end: 3, speaker: .me, text: "Hello there.")])
    }

    @Test("The speaker passed in labels every segment")
    func speakerLabel() {
        let s = TranscriptSegmentBuilder.segments(
            from: [RecognizedResult(text: "Hi all.", start: 0, end: 2),
                   RecognizedResult(text: "Next item.", start: 5, end: 7)],
            speaker: .others)
        #expect(s.map(\.speaker) == [.others, .others])
    }

    @Test("Blank results are dropped")
    func blank() {
        let s = build([RecognizedResult(text: " \n ", start: 0, end: 2),
                       RecognizedResult(text: "Okay, next.", start: 3, end: 5)])
        #expect(s.map(\.text) == ["Okay, next."])
    }

    @Test("Internal whitespace and newlines collapse to single spaces")
    func whitespace() {
        let s = build([RecognizedResult(text: "one\n two   three", start: 0, end: 2)])
        #expect(s.first?.text == "one two three")
    }

    @Test("Results are returned in time order")
    func sorted() {
        let s = build([RecognizedResult(text: "Second.", start: 5, end: 7),
                       RecognizedResult(text: "First.", start: 0, end: 2)])
        #expect(s.map(\.text) == ["First.", "Second."])
    }

    @Test("A long result with word timings is split at sentence ends")
    func splitLong() {
        let words = ["We", "start", "now.", "The", "budget", "is", "fine?", "Yes", "it", "is!",
                     "Good", "then", "moving", "on", "to", "the", "launch", "plan", "for", "spring"]
        let toks = tokens(words, from: 10, step: 1) // 20 s long
        let s = build([RecognizedResult(text: toks.map(\.text).joined(), start: 10, end: 30, tokens: toks)])
        #expect(s.map(\.text) == ["We start now.", "The budget is fine?", "Yes it is!",
                                  "Good then moving on to the launch plan for spring"])
        #expect(s.map(\.start) == [10, 13, 17, 20])
        #expect(s.map(\.end) == [13, 17, 20, 30])
    }

    @Test("A long result without word timings is kept whole (never cut blind)")
    func longNoTokens() {
        let s = build([RecognizedResult(text: "A. B. C.", start: 0, end: 40)])
        #expect(s.count == 1)
        #expect(s[0].end == 40)
    }

    @Test("A short result is kept whole even with sentence ends")
    func shortNotSplit() {
        let toks = tokens(["Yes.", "No.", "Maybe."], from: 0, step: 1)
        let s = build([RecognizedResult(text: "Yes. No. Maybe.", start: 0, end: 3, tokens: toks)])
        #expect(s.map(\.text) == ["Yes. No. Maybe."])
    }

    @Test("A very short fragment is merged into the previous segment when close in time")
    func mergeShort() {
        let s = build([RecognizedResult(text: "I think we should ship it", start: 0, end: 3),
                       RecognizedResult(text: "today.", start: 3.2, end: 3.6)])
        #expect(s == [TranscriptSegment(start: 0, end: 3.6, speaker: .me,
                                        text: "I think we should ship it today.")])
    }

    @Test("A short fragment far from its neighbours is kept, not merged or dropped")
    func farShortKept() {
        let s = build([RecognizedResult(text: "Let's begin.", start: 0, end: 3),
                       RecognizedResult(text: "Yes.", start: 10, end: 10.4)])
        #expect(s.map(\.text) == ["Let's begin.", "Yes."])
    }

    @Test("A short first fragment is merged into the following segment")
    func mergeShortFirst() {
        let s = build([RecognizedResult(text: "So,", start: 0, end: 0.3),
                       RecognizedResult(text: "where were we?", start: 0.5, end: 2.5)])
        #expect(s == [TranscriptSegment(start: 0, end: 2.5, speaker: .me, text: "So, where were we?")])
    }

    @Test("Merging never makes a segment longer than the maximum")
    func mergeCap() {
        let s = build([RecognizedResult(text: "Long talk", start: 0, end: 14.8),
                       RecognizedResult(text: "end.", start: 15, end: 15.5)])
        #expect(s.count == 2)
    }

    @Test("Times are clamped: no negative start, end never before start")
    func clamp() {
        let s = build([RecognizedResult(text: "Odd timing.", start: -0.5, end: -1)])
        #expect(s == [TranscriptSegment(start: 0, end: 0, speaker: .me, text: "Odd timing.")])
    }

    @Test("Same input gives the same segments (determinism)")
    func deterministic() throws {
        let toks = tokens(["One.", "Two", "three.", "Four"], from: 0, step: 5)
        let input = [RecognizedResult(text: "x", start: 0, end: 20, tokens: toks),
                     RecognizedResult(text: "tail", start: 20.2, end: 20.5)]
        // Sorted keys: JSONEncoder's default key order is not stable between runs.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let a = try encoder.encode(build(input))
        let b = try encoder.encode(build(input))
        #expect(build(input).map(\.text) == ["One.", "Two three.", "Four tail"])
        #expect(a == b)
    }
}
