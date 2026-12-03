import Foundation
import Testing
@testable import MatuCore

/// The notepad's time gutter: one label per paragraph of the editor text.
@Suite("Notepad gutter")
struct NotepadGutterTests {
    static func labels(_ m: NotepadModel) -> [String] { m.gutter.map(\.label) }

    @Test("One label per paragraph, blank lines included, in mm:ss")
    func onePerLine() {
        var m = NotepadModel()
        m.edit(to: "Budget", at: 62)
        m.edit(to: "Budget\n", at: 70)
        m.edit(to: "Budget\n\nHiring", at: 125)
        #expect(Self.labels(m) == ["01:02", "", "02:05"])
        #expect(m.gutter.count == m.text.components(separatedBy: "\n").count)
    }

    @Test("Editing in the middle of a line keeps its time")
    func editMiddle() {
        var m = NotepadModel()
        m.edit(to: "Budget ok\nHiring", at: 10)
        m.edit(to: "Budget ok\nHiring\n", at: 20)
        m.edit(to: "Budget is ok\nHiring", at: 90)
        #expect(Self.labels(m) == ["00:10", "00:10"])
    }

    @Test("Splitting a line with Return keeps the first part's time and stamps the second")
    func split() {
        var m = NotepadModel()
        m.edit(to: "Budget Hiring", at: 10)
        m.edit(to: "Budget\nHiring", at: 40)
        #expect(Self.labels(m) == ["00:10", "00:40"])
    }

    @Test("Joining two lines keeps the first line's time")
    func join() {
        var m = NotepadModel()
        m.edit(to: "Budget", at: 10)
        m.edit(to: "Budget\nHiring", at: 40)
        m.edit(to: "Budget Hiring", at: 50)
        #expect(Self.labels(m) == ["00:10"])
    }

    @Test("Pasting several lines stamps each new line with the paste time")
    func paste() {
        var m = NotepadModel()
        m.edit(to: "Agenda", at: 5)
        m.edit(to: "Agenda\none\ntwo\nthree", at: 300)
        #expect(Self.labels(m) == ["00:05", "05:00", "05:00", "05:00"])
    }

    @Test("A Mark line is flagged and carries its time; the empty line after it has none")
    func mark() {
        var m = NotepadModel()
        m.edit(to: "Budget", at: 10)
        m.addMark(at: 1421)
        #expect(m.gutter == [GutterLine(label: "00:10", isMark: false),
                             GutterLine(label: "23:41", isMark: true),
                             GutterLine(label: "", isMark: false)])
    }

    @Test("Guard: notes typed before recording have no time")
    func beforeRecording() {
        var m = NotepadModel(text: "Agenda\nQuestions")
        m.edit(to: "Agenda\nQuestions\nLater", at: nil)
        #expect(Self.labels(m) == ["", "", ""])
        m.edit(to: "Agenda\nQuestions\nLater\nDuring", at: 30)
        #expect(Self.labels(m) == ["", "", "", "00:30"])
    }

    @Test("Guard: a line cleared to blank loses its label")
    func cleared() {
        var m = NotepadModel()
        m.edit(to: "A", at: 5)
        m.edit(to: "", at: 6)
        #expect(Self.labels(m) == [""])
    }

    @Test("Guard: an hour or more shows h:mm:ss")
    func hours() {
        var m = NotepadModel()
        m.edit(to: "Late", at: 3725)
        #expect(Self.labels(m) == [TimeDisplay.elapsed(3725)])
    }

    @Test("Determinism: the same edits give the same gutter")
    func determinism() {
        func run() -> [GutterLine] {
            var m = NotepadModel()
            m.edit(to: "a", at: 1); m.edit(to: "a\nb", at: 2); m.addMark(at: 3); m.edit(to: "x\na\nb", at: 4)
            return m.gutter
        }
        #expect(run() == run())
    }
}
