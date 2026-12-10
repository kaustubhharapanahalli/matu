import Foundation
import Testing
@testable import MatuCore

@Suite("Notepad model")
struct NotepadModelTests {
    @Test("A line is stamped when it gets its first character, and keeps that time")
    func stamping() {
        var m = NotepadModel()
        m.edit(to: "B", at: 10)
        m.edit(to: "Bu", at: 11)
        m.edit(to: "Budget", at: 15)
        #expect(m.lines == [NoteLine(text: "Budget", time: 10, isMark: false)])
    }

    @Test("Editing one line keeps the other lines' times; Return stamps the new line")
    func multiLine() {
        var m = NotepadModel()
        m.edit(to: "Budget", at: 10)
        m.edit(to: "Budget\n", at: 20)
        m.edit(to: "Budget\nHiring", at: 30)
        m.edit(to: "Budget approved\nHiring", at: 40)
        #expect(m.lines.map(\.time) == [10, 30])
        m.edit(to: "Intro\nBudget approved\nHiring", at: 50)
        #expect(m.lines.map(\.time) == [50, 10, 30])
        #expect(m.lines.map(\.text) == ["Intro", "Budget approved", "Hiring"])
    }

    @Test("Guard: a line cleared to blank loses its time and is stamped anew")
    func clearedLine() {
        var m = NotepadModel()
        m.edit(to: "A", at: 5)
        m.edit(to: "", at: 6)
        m.edit(to: "B", at: 9)
        #expect(m.lines == [NoteLine(text: "B", time: 9, isMark: false)])
    }

    @Test("Guard: lines typed while not recording have no time")
    func notRecording() {
        var m = NotepadModel(text: "Agenda")
        m.edit(to: "Agenda\nPrep", at: nil)
        #expect(m.lines.map(\.time) == [nil, nil])
    }

    @Test("Mark appends a bare Mark with the exact elapsed time")
    func mark() {
        var m = NotepadModel()
        m.edit(to: "Budget", at: 10)
        m.addMark(at: 23 * 60 + 41.5)
        #expect(m.text == "Budget\n◆ 23:41\n")
        #expect(m.lines == [NoteLine(text: "Budget", time: 10, isMark: false),
                            NoteLine(text: "", time: 23 * 60 + 41.5, isMark: true)])
        m.edit(to: m.text + "next", at: 1500)
        #expect(m.lines.last == NoteLine(text: "next", time: 1500, isMark: false))
    }

    @Test("A typed Mark line keeps its text after the time")
    func typedMark() {
        var m = NotepadModel()
        m.edit(to: "◆ 23:41 warm-up", at: 1421)
        #expect(m.lines == [NoteLine(text: "warm-up", time: 1421, isMark: true)])
        #expect(NotepadModel.markText("◆ note") == "note")
    }

    @Test("Notes Markdown")
    func markdown() {
        let md = NotesMarkdown.render([NoteLine(text: "Budget", time: 65, isMark: false),
                                       NoteLine(text: "", time: 90, isMark: true),
                                       NoteLine(text: "pre", time: nil, isMark: false)], title: "Sync")
        #expect(md == "# Notes — Sync\n\n- [01:05] Budget\n- ◆ [01:30] Mark\n- pre\n")
        #expect(NotesMarkdown.render([], title: " ") == "# Notes — Untitled meeting\n\n_No notes._\n")
    }

    @Test("Determinism: the same edits give the same lines")
    func determinism() {
        func run() -> [NoteLine] {
            var m = NotepadModel()
            for (i, t) in ["a", "ab", "ab\n", "ab\nc", "x\nab\nc"].enumerated() { m.edit(to: t, at: Double(i)) }
            m.addMark(at: 9)
            return m.lines
        }
        #expect(run() == run())
    }
}

@Suite("Save debouncer")
struct SaveDebouncerTests {
    let t0 = P.now

    @Test("Saves after a quiet pause")
    func quiet() throws {
        var d = try SaveDebouncer(quiet: 1.5, maxWait: 10)
        #expect(!d.shouldSave(now: t0))
        d.noteEdit(at: t0)
        #expect(d.isDirty)
        #expect(!d.shouldSave(now: t0.addingTimeInterval(1)))
        #expect(d.shouldSave(now: t0.addingTimeInterval(1.5)))
        d.didSave()
        #expect(!d.isDirty && !d.shouldSave(now: t0.addingTimeInterval(100)))
    }

    @Test("Saves at least every maxWait while typing goes on")
    func maxWait() throws {
        var d = try SaveDebouncer(quiet: 1.5, maxWait: 10)
        for i in 0..<12 {
            let now = t0.addingTimeInterval(Double(i))
            d.noteEdit(at: now)
            #expect(d.shouldSave(now: now) == (i >= 10))
        }
    }

    @Test("Guard: a failed save stays dirty and retries after a pause")
    func failed() throws {
        var d = try SaveDebouncer()
        d.noteEdit(at: t0)
        d.didFail(at: t0.addingTimeInterval(2))
        #expect(d.isDirty)
        #expect(!d.shouldSave(now: t0.addingTimeInterval(3)))
        #expect(d.shouldSave(now: t0.addingTimeInterval(3.5)))
    }

    @Test("Guard: invalid intervals are refused", arguments: [(0.0, 10.0), (-1, 10), (5, 2), (.nan, 10), (1, .infinity)])
    func invalid(q: Double, w: Double) {
        #expect(throws: SaveDebouncer.ConfigError.self) { try SaveDebouncer(quiet: q, maxWait: w) }
    }
}

@Suite("Recorder state machine")
struct RecorderStateMachineTests {
    @Test("The full path: start, pause, resume, stop, process")
    func happyPath() throws {
        var p = RecorderPhase.idle
        for (e, expected) in [(RecorderEvent.start, RecorderPhase.starting), (.started, .recording), (.pause, .paused),
                              (.resume, .recording), (.stop, .stopping), (.stopped, .processing), (.processed, .idle)] {
            p = try RecorderStateMachine.next(p, on: e)
            #expect(p == expected)
        }
    }

    @Test("Failures go back to idle; stop works while paused")
    func failures() throws {
        #expect(try RecorderStateMachine.next(.starting, on: .startFailed) == .idle)
        #expect(try RecorderStateMachine.next(.stopping, on: .stopFailed) == .idle)
        #expect(try RecorderStateMachine.next(.paused, on: .stop) == .stopping)
    }

    @Test("Guard: every other transition is refused, never applied silently")
    func invalidTransitions() {
        let valid: Set<String> = ["idle.start", "starting.started", "starting.startFailed", "recording.pause",
                                  "paused.resume", "recording.stop", "paused.stop", "stopping.stopped",
                                  "stopping.stopFailed", "processing.processed"]
        var refused = 0
        for p in RecorderPhase.allCases {
            for e in RecorderEvent.allCases where !valid.contains("\(p.rawValue).\(e.rawValue)") {
                #expect(throws: RecorderTransitionError.invalid(from: p, event: e)) {
                    try RecorderStateMachine.next(p, on: e)
                }
                refused += 1
            }
        }
        #expect(refused == RecorderPhase.allCases.count * RecorderEvent.allCases.count - valid.count)
    }

    @Test("Phase flags")
    func flags() {
        #expect(RecorderPhase.allCases.filter(\.isCapturing) == [.recording, .paused])
        #expect(RecorderPhase.allCases.filter(\.canStart) == [.idle])
    }

    @Test("Processing steps follow the meeting status")
    func steps() {
        let s = ProcessingSteps.steps(status: .transcribing, duration: 48 * 60, hasTranscript: false)
        #expect(s.map(\.title) == ["Saved audio · 48 min", "Transcribing on device…", "Label speakers & merge",
                                   "Summarise with your notes"])
        #expect(s.map(\.state) == [.done, .active, .pending, .pending])
        #expect(ProcessingSteps.steps(status: .ready, duration: 1, hasTranscript: true).allSatisfy { $0.state == .done })
        #expect(ProcessingSteps.steps(status: .summarizing, duration: 1, hasTranscript: true).last?.state == .active)
        #expect(ProcessingSteps.steps(status: .waitingToSummarize, duration: 1, hasTranscript: true).map(\.state)
            == [.done, .done, .done, .pending])
    }

    @Test("Guard: a failure marks the step that failed and leaves later steps pending")
    func failedSteps() {
        #expect(ProcessingSteps.steps(status: .failed, duration: 1, hasTranscript: false).map(\.state)
            == [.done, .failed, .pending, .pending])
        #expect(ProcessingSteps.steps(status: .failed, duration: 1, hasTranscript: true).map(\.state)
            == [.done, .done, .done, .failed])
    }

    @Test("Determinism: transitions are a pure function")
    func determinism() throws {
        for p in RecorderPhase.allCases {
            for e in RecorderEvent.allCases {
                #expect((try? RecorderStateMachine.next(p, on: e)) == (try? RecorderStateMachine.next(p, on: e)))
            }
        }
    }
}

@Suite("Recording that stopped on a failure")
struct FailedRecordingTests {
    let meeting = Meeting(id: "2026-12-08_180109_cc4e", title: "Zoom call",
                          createdAt: Date(timeIntervalSince1970: 1_796_000_000), mode: .call)

    @Test("The recorded length and the reason are saved, and the meeting is marked failed")
    func savesLengthAndReason() {
        let m = FailedRecording.meeting(meeting, recordedSeconds: 4_330.5, reason: "Recording stopped early")
        #expect(m.status == .failed)
        #expect(m.duration == 4_330.5)
        #expect(m.errorMessage == "Recording stopped early")
        #expect(m.id == meeting.id && m.title == meeting.title && m.mode == meeting.mode)
    }

    @Test("Guard: an unusable length is saved as 0, which processing replaces with the transcript's end",
          arguments: [-1.0, .nan, .infinity])
    func unusableLength(_ seconds: Double) {
        #expect(FailedRecording.meeting(meeting, recordedSeconds: seconds, reason: "x").duration == 0)
    }

    @Test("Determinism: the same input gives the same meeting")
    func deterministic() {
        #expect(FailedRecording.meeting(meeting, recordedSeconds: 12, reason: "r")
            == FailedRecording.meeting(meeting, recordedSeconds: 12, reason: "r"))
    }
}
