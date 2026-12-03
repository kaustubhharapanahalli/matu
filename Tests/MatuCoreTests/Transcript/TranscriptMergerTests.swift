import Foundation
import Testing
@testable import MatuCore

/// Tests for the "Transcript merge" block.
@Suite("TranscriptMerger")
struct TranscriptMergerTests {
    private func seg(_ start: Double, _ end: Double, _ speaker: Speaker, _ text: String) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, speaker: speaker, text: text)
    }

    // MARK: Ordering

    @Test("Empty input gives empty output")
    func empty() {
        #expect(TranscriptMerger.merge(mic: [], system: []).isEmpty)
    }

    @Test("Segments interleave by start time")
    func interleavesByStart() {
        let mic = [seg(0, 2, .me, "Hi there."), seg(10, 12, .me, "Sounds good.")]
        let system = [seg(3, 8, .others, "Hello, thanks for joining."), seg(13, 15, .others, "Great.")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged.map(\.start) == [0, 3, 10, 13])
    }

    @Test("Unsorted input tracks are sorted")
    func sortsUnsortedTracks() {
        let mic = [seg(10, 12, .me, "Second thing."), seg(0, 2, .me, "First thing.")]
        let merged = TranscriptMerger.merge(mic: mic, system: [])
        #expect(merged.map(\.text) == ["First thing.", "Second thing."])
    }

    @Test("Same start: system before mic, then by end, then by text")
    func tieBreak() {
        let mic = [seg(5, 9, .me, "beta words here"), seg(5, 7, .me, "zeta words here"), seg(5, 7, .me, "alpha words here")]
        let system = [seg(5, 20, .others, "completely unrelated speech")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged.map(\.text) == [
            "completely unrelated speech", "alpha words here", "zeta words here", "beta words here",
        ])
    }

    @Test("Tie-break does not depend on input order")
    func tieBreakIsOrderIndependent() {
        let a = [seg(5, 7, .me, "alpha words here"), seg(5, 7, .me, "zeta words here"), seg(5, 9, .me, "beta")]
        let merged1 = TranscriptMerger.merge(mic: a, system: [])
        let merged2 = TranscriptMerger.merge(mic: a.reversed(), system: [])
        #expect(merged1 == merged2)
    }

    // MARK: Cleaning

    @Test("Text is trimmed and empty segments are dropped")
    func trimsAndDropsEmpty() {
        let mic = [seg(0, 1, .me, "  hello  \n"), seg(2, 3, .me, "   "), seg(4, 5, .me, "")]
        let system = [seg(6, 7, .others, "\t\n")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged == [seg(0, 1, .me, "hello")])
    }

    // MARK: Echo

    @Test("A mic segment repeating overlapping call audio is dropped as echo")
    func dropsEcho() {
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        let mic = [seg(10.4, 15.6, .me, "so the deadline for the draft is next friday")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged == system)
    }

    @Test("Echo with a few misheard or missing words is still dropped")
    func dropsImperfectEcho() {
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday, okay?")]
        let mic = [seg(11, 15.5, .me, "the deadline for a draft is next Friday okay")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged == system)
    }

    @Test("Echo split across two system segments is dropped")
    func dropsEchoAcrossSystemSegments() {
        let system = [
            seg(10, 12, .others, "We should rerun the baseline"),
            seg(12.2, 15, .others, "with the new learning rate."),
        ]
        let mic = [seg(10.3, 15.2, .me, "we should rerun the baseline with the new learning rate")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged == system)
    }

    @Test("Echo is matched within the time tolerance, and not beyond it")
    func echoTimeTolerance() {
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        let near = [seg(16.4, 20, .me, "So the deadline for the draft is next Friday.")]
        let far = [seg(16.6, 20, .me, "So the deadline for the draft is next Friday.")]
        #expect(TranscriptMerger.merge(mic: near, system: system) == system)
        #expect(TranscriptMerger.merge(mic: far, system: system).count == 2)
    }

    @Test("Genuine overlapping speech with different words is kept")
    func keepsGenuineOverlap() {
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        let mic = [seg(12, 14, .me, "Wait, can we push that to Monday?")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged.count == 2)
        #expect(merged.contains(mic[0]))
    }

    @Test("Same words said at a different time are kept, not treated as echo")
    func keepsRepeatAtDifferentTime() {
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        let mic = [seg(60, 64, .me, "So the deadline for the draft is next Friday.")]
        #expect(TranscriptMerger.merge(mic: mic, system: system).count == 2)
    }

    @Test("Same words in a different order are kept (similarity is order-aware)")
    func keepsReorderedWords() {
        let system = [seg(10, 15, .others, "friday next is draft the for deadline the so")]
        let mic = [seg(10, 15, .me, "so the deadline for the draft is next friday")]
        #expect(TranscriptMerger.merge(mic: mic, system: system).count == 2)
    }

    @Test("Mic segments shorter than the minimum token count are never dropped")
    func keepsShortInterjections() {
        let system = [seg(10, 15, .others, "Yeah, okay, so the deadline is Friday.")]
        let mic = [seg(10.2, 10.8, .me, "Yeah, okay.")]
        #expect(TranscriptMerger.merge(mic: mic, system: system).count == 2)
    }

    @Test("System segments are never dropped, even if they repeat the mic")
    func neverDropsSystem() {
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        let mic = [seg(10, 15, .me, "So the deadline for the draft is next Friday.")]
        let merged = TranscriptMerger.merge(mic: mic, system: system)
        #expect(merged.contains(system[0]))
    }

    @Test("The similarity threshold comes from MergeOptions")
    func thresholdFromOptions() {
        let system = [seg(10, 15, .others, "the deadline for the draft is friday")]
        let mic = [seg(10, 15, .me, "the deadline for the paper is monday")]  // 5 of 7 in order ≈ 0.71
        #expect(TranscriptMerger.merge(mic: mic, system: system).count == 2)
        let loose = MergeOptions(echoSimilarityThreshold: 0.7)
        #expect(TranscriptMerger.merge(mic: mic, system: system, options: loose).count == 1)
    }

    @Test("Similarity ignores case and punctuation")
    func similarityNormalises() {
        #expect(TranscriptMerger.similarity("Hello, World!", "hello world") == 1)
        #expect(TranscriptMerger.similarity("abc def", "") == 0)
        #expect(TranscriptMerger.tokens("It's 5 o'clock — done.") == ["it's", "5", "o'clock", "done"])
    }

    // MARK: In-person

    @Test("In-person mode: mic-only room segments pass through untouched")
    func inPersonPassThrough() {
        let mic = [seg(0, 3, .room, "Let's get started."), seg(3.5, 9, .room, "First item is the budget.")]
        #expect(TranscriptMerger.merge(mic: mic, system: []) == mic)
    }

    // MARK: Guards

    @Test("validated throws on a segment whose end is before its start")
    func guardEndBeforeStart() {
        let mic = [seg(0, 1, .me, "fine"), seg(5, 4, .me, "backwards")]
        #expect(throws: TranscriptError.invalidSegment(track: .mic, index: 1, reason: .endBeforeStart)) {
            try TranscriptMerger.validated(mic: mic, system: [])
        }
    }

    @Test("validated throws on a non-finite time", arguments: [Double.nan, .infinity, -.infinity])
    func guardNonFinite(_ bad: Double) {
        let system = [seg(bad, 3, .others, "broken")]
        #expect(throws: TranscriptError.invalidSegment(track: .system, index: 0, reason: .nonFiniteTime)) {
            try TranscriptMerger.validated(mic: [], system: system)
        }
        let system2 = [seg(0, bad, .others, "broken")]
        #expect(throws: TranscriptError.invalidSegment(track: .system, index: 0, reason: .nonFiniteTime)) {
            try TranscriptMerger.validated(mic: [], system: system2)
        }
    }

    @Test("validated throws on a negative start time")
    func guardNegativeStart() {
        let mic = [seg(-0.5, 1, .me, "early")]
        #expect(throws: TranscriptError.invalidSegment(track: .mic, index: 0, reason: .negativeStart)) {
            try TranscriptMerger.validated(mic: mic, system: [])
        }
    }

    @Test("validated checks segments even when their text is empty")
    func guardAppliesToEmptyText() {
        let mic = [seg(5, 4, .me, "  ")]
        #expect(throws: TranscriptError.self) { try TranscriptMerger.validated(mic: mic, system: []) }
    }

    @Test("validated throws on out-of-range options", arguments: [
        MergeOptions(echoTimeTolerance: -1),
        MergeOptions(echoTimeTolerance: .nan),
        MergeOptions(echoSimilarityThreshold: 0),
        MergeOptions(echoSimilarityThreshold: 1.01),
        MergeOptions(echoSimilarityThreshold: .nan),
        MergeOptions(echoMinimumTokens: 0),
    ])
    func guardOptions(_ options: MergeOptions) {
        #expect(throws: TranscriptError.self) {
            try TranscriptMerger.validated(mic: [], system: [], options: options)
        }
    }

    @Test("validated on valid input equals merge")
    func validatedMatchesMerge() throws {
        let mic = [seg(0, 2, .me, "Hi."), seg(10.4, 15.6, .me, "so the deadline for the draft is next friday")]
        let system = [seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        #expect(try TranscriptMerger.validated(mic: mic, system: system) == TranscriptMerger.merge(mic: mic, system: system))
    }

    @Test("merge keeps an invalid segment rather than dropping it, and stays deterministic")
    func mergeKeepsInvalid() {
        let mic = [seg(.nan, 2, .me, "broken time words"), seg(1, 2, .me, "fine words here")]
        let system = [seg(1, 3, .others, "other words entirely")]
        let a = TranscriptMerger.merge(mic: mic, system: system)
        let b = TranscriptMerger.merge(mic: mic.reversed(), system: system)
        #expect(a.count == 3)
        #expect(a.map(\.text) == b.map(\.text))
    }

    // MARK: Determinism

    @Test("Merging the same input twice gives byte-identical JSON")
    func deterministic() throws {
        let mic = [seg(0, 2, .me, "Hi."), seg(5, 7, .me, "alpha words here"), seg(10.4, 15.6, .me, "so the deadline for the draft is next friday")]
        let system = [seg(5, 7, .others, "beta words here"), seg(10, 15, .others, "So the deadline for the draft is next Friday.")]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let a = try encoder.encode(TranscriptMerger.merge(mic: mic, system: system))
        let b = try encoder.encode(TranscriptMerger.merge(mic: mic, system: system))
        #expect(a == b)
    }
}
