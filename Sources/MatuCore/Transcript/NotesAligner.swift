import Foundation

/// A note line or Mark together with the transcript around it.
public struct AlignedNote: Codable, Hashable, Sendable {
    /// The note as typed (or the Mark), unchanged.
    public var note: NoteLine
    /// Indices into the transcript passed to ``NotesAligner/align(_:to:window:)``
    /// of every segment overlapping the note's window, ascending. Empty when
    /// the note has no time or nothing was said in its window.
    public var segmentIndices: [Int]
    /// From the earliest start to the latest end of those segments; `nil` when
    /// `segmentIndices` is empty.
    public var timeRange: ClosedRange<Double>?

    /// Creates an aligned note.
    ///
    /// - Parameters:
    ///   - note: The note.
    ///   - segmentIndices: Ascending indices of the context segments.
    ///   - timeRange: Span of those segments, or `nil` when there are none.
    public init(note: NoteLine, segmentIndices: [Int], timeRange: ClosedRange<Double>?) {
        self.note = note
        self.segmentIndices = segmentIndices
        self.timeRange = timeRange
    }
}

/// Attaches each typed note line and Mark to the stretch of transcript it was
/// written about.
///
/// People type a note a few seconds *after* hearing the thing it records, so
/// the window around a note's time reaches twice as far back as forward:
/// two thirds of `window` before the note, one third after. At the default
/// 90 s that is 60 s back and 30 s ahead.
public enum NotesAligner {
    /// Aligns notes to a transcript.
    ///
    /// A segment is context for a note at time `t` when it overlaps
    /// `[t - lookBack, t + lookAhead]`, edges inclusive. Notes with `time == nil`
    /// (typed before recording) align to nothing and are kept, as are notes
    /// whose time is not a finite, non-negative number (use
    /// ``validated(_:to:window:)`` to reject those). Marks align exactly like
    /// typed lines. Output has one entry per note, in input order.
    ///
    /// - Parameters:
    ///   - notes: Note lines and Marks, in any order.
    ///   - segments: The merged transcript (normally the output of
    ///     ``TranscriptMerger/merge(mic:system:options:)``). Indices in the
    ///     result refer to this array.
    ///   - window: Total width of the context window in seconds.
    /// - Returns: One ``AlignedNote`` per note, in the same order.
    public static func align(_ notes: [NoteLine],
                             to segments: [TranscriptSegment],
                             window: Double = 90) -> [AlignedNote] {
        let back = lookBack(window: window)
        let ahead = lookAhead(window: window)
        return notes.map { note in
            guard let t = note.time, t.isFinite, t >= 0, back.isFinite, ahead.isFinite else {
                return AlignedNote(note: note, segmentIndices: [], timeRange: nil)
            }
            let lo = t - back
            let hi = t + ahead
            var indices: [Int] = []
            var first = Double.infinity
            var last = -Double.infinity
            for (i, s) in segments.enumerated() where s.start <= hi && s.end >= lo {
                indices.append(i)
                first = min(first, s.start)
                last = max(last, s.end)
            }
            return AlignedNote(note: note, segmentIndices: indices,
                               timeRange: indices.isEmpty ? nil : first...last)
        }
    }

    /// Checks the window and every note time, then aligns.
    ///
    /// - Parameters:
    ///   - notes: Note lines and Marks.
    ///   - segments: The merged transcript.
    ///   - window: Total width of the context window in seconds.
    /// - Returns: The same result as ``align(_:to:window:)``.
    /// - Throws: `TranscriptError.invalidWindow` when `window` is not finite
    ///   and positive; `TranscriptError.invalidNoteTime(index:)` for the first
    ///   note whose time is NaN, infinite or negative.
    public static func validated(_ notes: [NoteLine],
                                 to segments: [TranscriptSegment],
                                 window: Double = 90) throws -> [AlignedNote] {
        guard window.isFinite, window > 0 else { throw TranscriptError.invalidWindow }
        for (index, note) in notes.enumerated() {
            if let t = note.time, !(t.isFinite && t >= 0) {
                throw TranscriptError.invalidNoteTime(index: index)
            }
        }
        return align(notes, to: segments, window: window)
    }

    /// Seconds before a note's time that count as its context.
    ///
    /// - Parameters:
    ///   - window: Total window width in seconds.
    /// - Returns: Two thirds of `window`.
    public static func lookBack(window: Double) -> Double { window * 2 / 3 }

    /// Seconds after a note's time that count as its context.
    ///
    /// - Parameters:
    ///   - window: Total window width in seconds.
    /// - Returns: One third of `window`.
    public static func lookAhead(window: Double) -> Double { window / 3 }
}
