import Foundation
import Testing
@testable import MatuCore

/// Tests for the "Notes alignment" block.
@Suite("NotesAligner")
struct NotesAlignerTests {
    private func seg(_ start: Double, _ end: Double, _ speaker: Speaker = .others, _ text: String = "words") -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, speaker: speaker, text: text)
    }

    /// One 5-second segment every 10 s, from 0 to 290 s.
    private var transcript: [TranscriptSegment] {
        (0..<30).map { seg(Double($0) * 10, Double($0) * 10 + 5) }
    }

    @Test("The window reaches twice as far back as forward (60 s back, 30 s ahead at the default 90 s)")
    func windowSplit() {
        #expect(NotesAligner.lookBack(window: 90) == 60)
        #expect(NotesAligner.lookAhead(window: 90) == 30)
        #expect(NotesAligner.lookBack(window: 30) + NotesAligner.lookAhead(window: 30) == 30)
    }

    @Test("A note aligns to every segment overlapping [t - back, t + ahead]")
    func alignsToWindow() {
        let note = NoteLine(text: "deadline Friday", time: 150)
        let aligned = NotesAligner.align([note], to: transcript)
        // Window [90, 180]: segments starting 90…180; the one at 80–85 ends before 90.
        #expect(aligned == [AlignedNote(note: note, segmentIndices: Array(9...18), timeRange: 90...185)])
    }

    @Test("Window edges are inclusive")
    func inclusiveEdges() {
        let segs = [seg(0, 40), seg(40, 50), seg(80, 90), seg(90, 95)]
        // t = 100, window 90 → [40, 130]: the 0–40 segment touches 40 and is in.
        let aligned = NotesAligner.align([NoteLine(text: "x", time: 100)], to: segs)
        #expect(aligned[0].segmentIndices == [0, 1, 2, 3])
    }

    @Test("The window reaches further back than forward")
    func asymmetric() {
        let segs = [seg(45, 50, .others, "said 55 s before"), seg(145, 150, .others, "said 45 s after")]
        let aligned = NotesAligner.align([NoteLine(text: "x", time: 100)], to: segs)
        #expect(aligned[0].segmentIndices == [0])
    }

    @Test("A long segment that started before the window but runs into it is included")
    func longSegmentOverlaps() {
        let segs = [seg(0, 120, .others, "a long monologue"), seg(130, 131), seg(140, 141)]
        let aligned = NotesAligner.align([NoteLine(text: "x", time: 200)], to: segs)
        // Window [140, 230]: the monologue ends at 120, so it is out; 140–141 is in.
        #expect(aligned[0].segmentIndices == [2])
        let aligned2 = NotesAligner.align([NoteLine(text: "x", time: 170)], to: segs)
        // Window [110, 200]: monologue (ends 120) is in, as are both later ones.
        #expect(aligned2[0].segmentIndices == [0, 1, 2])
        #expect(aligned2[0].timeRange == 0...141)
    }

    @Test("Indices are ascending even when an earlier-starting segment overlaps and a later one does not")
    func nonContiguous() {
        // Sorted by start: 0–200 (long), 10–12 (short, before the window), 150–155.
        let segs = [seg(0, 200), seg(10, 12), seg(150, 155)]
        let aligned = NotesAligner.align([NoteLine(text: "x", time: 160)], to: segs)
        #expect(aligned[0].segmentIndices == [0, 2])
    }

    @Test("A note typed before recording (time nil) aligns to nothing and is kept")
    func nilTimeKept() {
        let note = NoteLine(text: "Agenda: budget, hiring", time: nil)
        let aligned = NotesAligner.align([note], to: transcript)
        #expect(aligned == [AlignedNote(note: note, segmentIndices: [], timeRange: nil)])
    }

    @Test("A note in silence aligns to nothing and is kept")
    func silenceKept() {
        let note = NoteLine(text: "late thought", time: 1000)
        let aligned = NotesAligner.align([note], to: transcript)
        #expect(aligned == [AlignedNote(note: note, segmentIndices: [], timeRange: nil)])
    }

    @Test("Marks align exactly like typed notes")
    func marksAlignTheSame() {
        let mark = NoteLine(text: "", time: 150, isMark: true)
        let typed = NoteLine(text: "", time: 150, isMark: false)
        let a = NotesAligner.align([mark, typed], to: transcript)
        #expect(a[0].note.isMark)
        #expect(a[0].segmentIndices == a[1].segmentIndices)
        #expect(a[0].timeRange == a[1].timeRange)
    }

    @Test("Output keeps note order and count, including duplicates")
    func keepsOrder() {
        let notes = [NoteLine(text: "b", time: 200), NoteLine(text: "a", time: nil), NoteLine(text: "b", time: 200), NoteLine(text: "c", time: 10)]
        let aligned = NotesAligner.align(notes, to: transcript)
        #expect(aligned.map(\.note) == notes)
    }

    @Test("Empty transcript: every note is kept, aligned to nothing")
    func emptyTranscript() {
        let notes = [NoteLine(text: "a", time: 5), NoteLine(text: "b", time: nil)]
        let aligned = NotesAligner.align(notes, to: [])
        #expect(aligned.map(\.segmentIndices) == [[], []])
        #expect(aligned.map(\.note) == notes)
    }

    @Test("A note at time 0 does not reach into negative time")
    func noteAtZero() {
        let aligned = NotesAligner.align([NoteLine(text: "x", time: 0)], to: transcript)
        #expect(aligned[0].segmentIndices == [0, 1, 2, 3])
    }

    // MARK: Guards

    @Test("validated throws on a window that is not finite and positive", arguments: [0, -5, Double.nan, .infinity])
    func guardWindow(_ w: Double) {
        #expect(throws: TranscriptError.invalidWindow) {
            try NotesAligner.validated([], to: [], window: w)
        }
    }

    @Test("validated throws on a note time that is NaN, infinite or negative", arguments: [Double.nan, .infinity, -1])
    func guardNoteTime(_ t: Double) {
        let notes = [NoteLine(text: "ok", time: 3), NoteLine(text: "bad", time: t)]
        #expect(throws: TranscriptError.invalidNoteTime(index: 1)) {
            try NotesAligner.validated(notes, to: [])
        }
    }

    @Test("validated equals align on valid input")
    func validatedMatchesAlign() throws {
        let notes = [NoteLine(text: "a", time: 150), NoteLine(text: "b", time: nil)]
        #expect(try NotesAligner.validated(notes, to: transcript) == NotesAligner.align(notes, to: transcript))
    }

    @Test("align with an invalid note time keeps the note, aligned to nothing")
    func alignKeepsInvalidTime() {
        let aligned = NotesAligner.align([NoteLine(text: "bad", time: .nan)], to: transcript)
        #expect(aligned.count == 1)
        #expect(aligned[0].segmentIndices.isEmpty)
    }

    // MARK: Determinism

    @Test("Aligning the same input twice gives byte-identical JSON")
    func deterministic() throws {
        let notes = [NoteLine(text: "a", time: 150), NoteLine(text: "b", time: nil), NoteLine(text: "", time: 40, isMark: true)]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let a = try encoder.encode(NotesAligner.align(notes, to: transcript))
        let b = try encoder.encode(NotesAligner.align(notes, to: transcript))
        #expect(a == b)
    }
}
