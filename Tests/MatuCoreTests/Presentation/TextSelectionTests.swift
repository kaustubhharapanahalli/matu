import AppKit
import Foundation
import Testing
@testable import MatuCore

/// Tests for keeping a text view's selection valid when its text is
/// replaced. An empty or out-of-range selection makes AppKit throw
/// `NSInvalidArgumentException` inside a SwiftUI update, which left the
/// app's observation state broken and crashed it seconds later (seen
/// 2026-12-03, after a summary failed).
@Suite("TextSelection")
struct TextSelectionTests {
    @Test("guard: the result is never empty, even when every range is past the new end",
          arguments: [[], [NSRange(location: 40, length: 3)], [NSRange(location: 10, length: 0)]] as [[NSRange]])
    func neverEmpty(ranges: [NSRange]) {
        #expect(!TextSelection.clamped(ranges, toLength: 0).isEmpty)
        #expect(!TextSelection.clamped(ranges, toLength: 5).isEmpty)
    }

    @Test("an empty selection becomes a cursor at the end of the text")
    func emptyBecomesCursorAtEnd() {
        #expect(TextSelection.clamped([], toLength: 7) == [NSRange(location: 7, length: 0)])
    }

    @Test("ranges inside the text are kept unchanged")
    func validKept() {
        let ranges = [NSRange(location: 0, length: 2), NSRange(location: 5, length: 1)]
        #expect(TextSelection.clamped(ranges, toLength: 10) == ranges)
    }

    @Test("a range running past the end is cut at the end; one starting past it becomes a cursor at the end")
    func clampedToEnd() {
        #expect(TextSelection.clamped([NSRange(location: 3, length: 10)], toLength: 5)
                == [NSRange(location: 3, length: 2)])
        #expect(TextSelection.clamped([NSRange(location: 9, length: 4)], toLength: 5)
                == [NSRange(location: 5, length: 0)])
    }

    @Test("guard: ranges that clamp to the same place appear once, in order")
    func deduplicatedAndSorted() {
        let ranges = [NSRange(location: 20, length: 0), NSRange(location: 1, length: 1), NSRange(location: 30, length: 2)]
        #expect(TextSelection.clamped(ranges, toLength: 4)
                == [NSRange(location: 1, length: 1), NSRange(location: 4, length: 0)])
    }

    @Test("guard: every range is inside the text", arguments: [0, 1, 6, 50])
    func withinBounds(length: Int) {
        let ranges = [NSRange(location: 0, length: 100), NSRange(location: 3, length: 0),
                      NSRange(location: 49, length: 7), NSRange(location: 200, length: 1)]
        for r in TextSelection.clamped(ranges, toLength: length) {
            #expect(r.location >= 0 && NSMaxRange(r) <= length, "\(r) for length \(length)")
        }
    }

    /// Functional: the notepad's update, on a real text view. The cursor at
    /// the end of a long note, then the note replaced by a shorter one, is
    /// the case that threw.
    @Test("a real NSTextView accepts the clamped selection after its text shrinks")
    @MainActor
    func realTextView() {
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        for replacement in ["", "Short"] {
            tv.string = "A long note typed during the meeting"
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))

            let previous = tv.selectedRanges.map(\.rangeValue)
            tv.string = replacement
            let length = (replacement as NSString).length
            tv.selectedRanges = TextSelection.clamped(previous, toLength: length).map { NSValue(range: $0) }
            #expect(tv.selectedRanges.map(\.rangeValue) == [NSRange(location: length, length: 0)])
        }
    }
}
