import Foundation
import Testing
@testable import MatuCore

@Suite("Ask inspector")
struct AskInspectorTests {
    @Test("Closed at first; the Ask button toggles it")
    func toggle() {
        var s = AskInspectorState()
        #expect(!s.isOpen)
        s.toggle(); #expect(s.isOpen)
        s.toggle(); #expect(!s.isOpen)
    }

    @Test("Functional: open, ask a suggestion, then switch meetings")
    func flow() {
        var s = AskInspectorState()
        s.show(meetingID: "m1")
        s.toggle()
        s.draft = AskInspectorState.suggestions[0]
        #expect(s.submit(hasTranscript: true, busy: false) == "What did I promise?")
        #expect(s.draft.isEmpty)
        s.draft = "half typed"
        s.show(meetingID: "m2")
        #expect(s.isOpen, "the inspector stays open across meetings")
        #expect(s.draft.isEmpty, "a draft belongs to its meeting")
    }

    @Test("The suggestions are the two the design shows")
    func suggestions() {
        #expect(AskInspectorState.suggestions == ["What did I promise?", "Who owns what?"])
    }

    @Test("Guard: a blank question is not sent")
    func blank() {
        var s = AskInspectorState()
        s.draft = "   \n"
        #expect(s.submit(hasTranscript: true, busy: false) == nil)
        #expect(s.draft == "   \n")
    }

    @Test("Guard: nothing is sent while an answer is coming")
    func busy() {
        var s = AskInspectorState()
        s.draft = "Who?"
        #expect(s.submit(hasTranscript: true, busy: true) == nil)
        #expect(s.draft == "Who?")
        #expect(AskInspectorState.unavailableReason(hasTranscript: true, busy: true) == "Answering the last question…")
    }

    @Test("Guard: without a transcript there is nothing to ask, and the reason says so")
    func noTranscript() {
        var s = AskInspectorState()
        s.draft = "Who?"
        #expect(s.submit(hasTranscript: false, busy: false) == nil)
        #expect(AskInspectorState.unavailableReason(hasTranscript: false, busy: false)
                == "There is no transcript to ask about yet.")
        #expect(AskInspectorState.unavailableReason(hasTranscript: true, busy: false) == nil)
    }

    @Test("Guard: the same meeting again keeps the draft")
    func sameMeeting() {
        var s = AskInspectorState()
        s.show(meetingID: "m1"); s.draft = "x"; s.show(meetingID: "m1")
        #expect(s.draft == "x")
    }

    @Test("Determinism: the same steps give the same state")
    func determinism() {
        func run() -> AskInspectorState {
            var s = AskInspectorState(); s.show(meetingID: "a"); s.toggle(); s.draft = " q "
            _ = s.submit(hasTranscript: true, busy: false); return s
        }
        #expect(run() == run())
    }
}
