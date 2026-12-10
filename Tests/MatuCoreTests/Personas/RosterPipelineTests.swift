import Foundation
import Testing
@testable import MatuCore

/// Functional tests: the pipeline fixture meeting after the user answered
/// "Who was here?". Priya sounds like the fixture's first voice ([1, 0, 0])
/// and Sam like the second ([0, 1, 0]).
@Suite("Roster: pipeline")
struct RosterPipelineTests {
    static let priya = "p-00000001"
    static let sam = "p-00000002"

    static func run(present: [String]?, profiler: FakeVoiceProfiler?, mode: CaptureMode = .call,
                    in root: TempRoot) async throws
        -> (store: MeetingStore, meeting: Meeting, chat: PipelineFakeChat, transcriber: PipelineFakeTranscriber,
            root: TempRoot) {
        let store = MeetingStore(root: root.url)
        try PersonaStore(root: store.root).save(try VoiceFixtures.book())
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let transcriber = mode == .call
            ? try PipelineFakeTranscriber.callFixture()
            : PipelineFakeTranscriber([.room: .segments(try PipelineFixtures.system())])
        let pipeline = MeetingPipeline(store: store, transcriber: transcriber, chat: chat,
                                       clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc,
                                       voiceProfiler: profiler)
        var m = PipelineFixtures.meeting(mode: mode, attendees: ["Advisor"])
        m.present = present
        let meeting = try PipelineFixtures.create(m, in: store)
        let done = try await pipeline.process(id: meeting.id, settings: PipelineFixtures.settings)
        return (store, done, chat, transcriber, root)  // root keeps the folder alive
    }

    static func twoVoices() -> FakeVoiceProfiler {
        FakeVoiceProfiler(["system.caf": .turns(FakeVoiceProfiler.twoVoices),
                           "mic.caf": .turns(FakeVoiceProfiler.twoVoices)])
    }

    @Test("Functional: the people present give the voice model an exact count, without the user on a call")
    func exactCount() async throws {
        let p = Self.twoVoices()
        _ = try await Self.run(present: ["me", Self.priya, Self.sam], profiler: p, in: try TempRoot())
        #expect(p.calls == [.init(fileName: "system.caf", voices: .exactly(2))])
        let room = Self.twoVoices()
        _ = try await Self.run(present: ["me", Self.priya], profiler: room, mode: .inPerson, in: try TempRoot())
        #expect(room.calls == [.init(fileName: "mic.caf", voices: .exactly(2))])
    }

    @Test("Functional: the profiled track is cut where the voice changes; the Me track is not")
    func splitsPassed() async throws {
        let run = try await Self.run(present: ["me", Self.priya, Self.sam], profiler: Self.twoVoices(),
                                     in: try TempRoot())
        #expect(run.transcriber.splits[.others] == [100])
        #expect(run.transcriber.splits[.me] == [])
    }

    @Test("Functional: voices are named after the people present, in the transcript and in the summary prompt")
    func namesInSummary() async throws {
        let run = try await Self.run(present: ["me", Self.priya, Self.sam], profiler: Self.twoVoices(),
                                     in: try TempRoot())
        #expect(run.meeting.status == .ready)
        let md = try PipelineFixtures.text(.transcriptMarkdown, run.meeting.id, run.store)
        #expect(md.contains("**[00:00] Priya Raman:** Hi, thanks for making time."))
        #expect(md.contains("**[01:41] Sam Lee:** Does it beat the baseline"))
        let user = try #require(run.chat.requests.first?.messages[1].content)
        #expect(user.contains("[00:00] Priya Raman: Hi, thanks for making time."))
        #expect(!user.contains("Voice 1"))
    }

    @Test("Functional: someone present who never spoke is still listed as a participant")
    func silentParticipant() async throws {
        let one = FakeVoiceProfiler(["system.caf": .turns([VoiceFixtures.turn(0, 300, 0, [1, 0, 0])])])
        let run = try await Self.run(present: ["me", Self.priya, Self.sam], profiler: one, in: try TempRoot())
        let user = try #require(run.chat.requests.first?.messages[1].content)
        #expect(user.contains("Priya Raman"))
        #expect(user.contains("- Sam Lee"))
    }

    @Test("Functional: on a call with one other person and no voice model, every Others line is theirs")
    func oneOtherNoProfiler() async throws {
        let run = try await Self.run(present: ["me", Self.sam], profiler: nil, in: try TempRoot())
        let md = try PipelineFixtures.text(.transcriptMarkdown, run.meeting.id, run.store)
        #expect(md.contains("**[00:00] Sam Lee:** Hi, thanks for making time."))
        #expect(!md.contains("Others:"))
    }

    @Test("Guard: without an answer to \"Who was here?\" nothing is named by itself")
    func noAnswerNoNames() async throws {
        let run = try await Self.run(present: nil, profiler: Self.twoVoices(), in: try TempRoot())
        let md = try PipelineFixtures.text(.transcriptMarkdown, run.meeting.id, run.store)
        // The fixture's single calendar attendee names the track, as before.
        #expect(md.contains("**[00:00] Advisor:**"))
        #expect(!md.contains("Priya Raman:") && !md.contains("Sam Lee:"))
    }

    @Test("Determinism: the same answer and voices give the same transcript and prompt")
    func deterministic() async throws {
        let a = try await Self.run(present: ["me", Self.priya, Self.sam], profiler: Self.twoVoices(), in: try TempRoot())
        let b = try await Self.run(present: ["me", Self.priya, Self.sam], profiler: Self.twoVoices(), in: try TempRoot())
        #expect(try PipelineFixtures.text(.transcriptMarkdown, a.meeting.id, a.store)
            == PipelineFixtures.text(.transcriptMarkdown, b.meeting.id, b.store))
        #expect(a.chat.requests.first?.messages == b.chat.requests.first?.messages)
    }
}
