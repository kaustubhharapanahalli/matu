import Foundation
import Testing
@testable import MatuCore

@Suite("Work states, failures and the empty library")
struct MeetingStateTests {
    static let offline = MeetingPipeline.message(
        for: ChatModelError.serverUnreachable(URL(string: "http://127.0.0.1:1234/v1")!),
        settings: PipelineSettings(model: "gemma"))

    @Test("Each meeting status has the guide's work-state form, with a word")
    func states() {
        #expect(WorkState.of(P.meeting(status: .recording), hasTranscript: false) == .running)
        #expect(WorkState.of(P.meeting(status: .transcribing), hasTranscript: false) == .loading("Transcribing…"))
        #expect(WorkState.of(P.meeting(status: .summarizing), hasTranscript: true) == .loading("Summarising…"))
        #expect(WorkState.of(P.meeting(status: .ready), hasTranscript: true) == .done)
        #expect(WorkState.of(P.meeting(status: .waitingToSummarize), hasTranscript: true) == .pending)
        #expect(WorkState.of(P.meeting(status: .failed, error: "x"), hasTranscript: true) == .error)
        #expect(WorkState.of(P.meeting(status: .failed, error: Self.offline), hasTranscript: true) == .offline)
        #expect(WorkState.running.word == "Recording")
        #expect(WorkState.done.word == "Ready")
        #expect(WorkState.error.word == "Failed")
        #expect(WorkState.offline.word == "Model server offline")
        #expect(WorkState.pending.word == "Waiting")
    }

    @Test("Functional: a summary that failed because the server was offline shows the offline form, the saved transcript and both fixes")
    func offlineNotice() throws {
        let n = try #require(FailureNotice.of(P.meeting(status: .failed, error: Self.offline), hasTranscript: true))
        #expect(n.state == .offline)
        #expect(n.title == "The summary failed.")
        #expect(n.detail == Self.offline)
        #expect(n.saved == "The transcript is saved.")
        #expect(n.actions == [.summarizeAgain, .openSettings])
        #expect(n.actions.map(\.title) == ["Summarise again", "Open Settings"])
    }

    @Test("A failure before any transcript offers Process again and Open Settings")
    func noTranscript() throws {
        let n = try #require(FailureNotice.of(P.meeting(status: .failed, error: "mic.caf is missing"), hasTranscript: false))
        #expect(n.title == "Processing failed.")
        #expect(n.saved == "The recording is kept.")
        #expect(n.actions == [.processAgain, .openSettings])
        #expect(n.actions.map(\.title) == ["Process again", "Open Settings"])
    }

    @Test("Guard: a failure with no recorded reason says so")
    func noReason() throws {
        let n = try #require(FailureNotice.of(P.meeting(status: .failed, error: "  "), hasTranscript: true))
        #expect(n.detail == "No reason was recorded.")
    }

    @Test("Guard: a meeting that did not fail has no notice")
    func notFailed() {
        for s in [MeetingStatus.ready, .recording, .transcribing, .summarizing] {
            #expect(FailureNotice.of(P.meeting(status: s), hasTranscript: true) == nil)
        }
    }

    @Test("An empty library invites recording or importing")
    func emptyLibrary() throws {
        let e = try #require(LibraryEmptyState.of(total: 0, shown: 0, query: "", filter: .all))
        #expect(e == .noMeetings)
        #expect(e.title == "No meetings yet")
        #expect(e.detail == "Record a call or a conversation from the menu bar, or import an audio or video file you already have.")
        #expect(e.showsImport)
    }

    @Test("A search with no results names the search; a filter with none names the filter")
    func noMatches() {
        let q = LibraryEmptyState.of(total: 5, shown: 0, query: " seeds ", filter: .all)
        #expect(q == .noMatches("seeds"))
        #expect(q?.title == "Nothing matches “seeds”")
        #expect(q?.showsImport == false)
        let f = LibraryEmptyState.of(total: 5, shown: 0, query: "", filter: .openActions)
        #expect(f == .filterEmpty(.openActions))
        #expect(f?.title == "No open actions")
    }

    @Test("Guard: a library with rows shown is not empty")
    func notEmpty() {
        #expect(LibraryEmptyState.of(total: 5, shown: 2, query: "", filter: .all) == nil)
    }

    @Test("Determinism")
    func determinism() {
        let m = P.meeting(status: .failed, error: Self.offline)
        #expect(FailureNotice.of(m, hasTranscript: true) == FailureNotice.of(m, hasTranscript: true))
    }
}
