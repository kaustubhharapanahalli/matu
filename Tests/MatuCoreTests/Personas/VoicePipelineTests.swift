import Foundation
import Testing
@testable import MatuCore

/// A scripted ``VoiceProfiling``: records every call and answers per file name.
final class FakeVoiceProfiler: VoiceProfiling, @unchecked Sendable {
    enum Reply {
        case turns([SpeakerTurn])
        case error(any Error)
    }

    struct Call: Equatable {
        var fileName: String
        var expectedVoices: Int?
    }

    let modelID: String
    private let lock = NSLock()
    private let replies: [String: Reply]
    private var _calls: [Call] = []

    init(_ replies: [String: Reply], modelID: String = VoiceFixtures.model) {
        self.replies = replies
        self.modelID = modelID
    }

    var calls: [Call] { lock.withLock { _calls } }

    func turns(in file: URL, expectedVoices: Int?) async throws -> [SpeakerTurn] {
        lock.withLock { _calls.append(Call(fileName: file.lastPathComponent, expectedVoices: expectedVoices)) }
        switch replies[file.lastPathComponent] {
        case .turns(let t): return t
        case .error(let e): throw e
        case nil:
            Issue.record("FakeVoiceProfiler has no reply for \(file.lastPathComponent)")
            throw CocoaError(.fileReadUnknown)
        }
    }

    /// The Others track of the pipeline fixture: one voice until 100 s, another after.
    static let twoVoices: [SpeakerTurn] = [
        VoiceFixtures.turn(0, 100, 0, [1, 0, 0]),
        VoiceFixtures.turn(100, 300, 1, [0, 1, 0]),
    ]
}

struct DiarizationFailed: Error, CustomStringConvertible {
    var description: String { "The voice model could not be loaded." }
}

/// Functional tests: the pipeline fixture meeting with a voice profiler.
@Suite("Voices: pipeline")
struct VoicePipelineTests {
    static func run(_ profiler: FakeVoiceProfiler?, mode: CaptureMode = .call,
                    attendees: [String]? = ["Advisor", "Priya"],
                    in root: TempRoot) async throws -> (store: MeetingStore, meeting: Meeting, chat: PipelineFakeChat) {
        let store = MeetingStore(root: root.url)
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let transcriber = mode == .call
            ? try PipelineFakeTranscriber.callFixture()
            : PipelineFakeTranscriber([.room: .segments(try PipelineFixtures.system())])
        let pipeline = MeetingPipeline(store: store, transcriber: transcriber, chat: chat,
                                       clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc,
                                       voiceProfiler: profiler)
        let meeting = try PipelineFixtures.create(PipelineFixtures.meeting(mode: mode, attendees: attendees), in: store)
        let done = try await pipeline.process(id: meeting.id, settings: PipelineFixtures.settings)
        return (store, done, chat)
    }

    @Test("Functional: a call's Others track is split into voices, hinted by the attendee count")
    func callOthersTrack() async throws {
        let root = try TempRoot()
        let profiler = FakeVoiceProfiler(["system.caf": .turns(FakeVoiceProfiler.twoVoices)])
        let (store, meeting, chat) = try await Self.run(profiler, in: root)
        #expect(meeting.status == .ready)
        #expect(profiler.calls == [.init(fileName: "system.caf", expectedVoices: 2)])

        let voices = try #require(try store.loadVoices(id: meeting.id))
        #expect(voices.model == VoiceFixtures.model)
        #expect(voices.tracks == [TrackVoices(track: .others, turns: FakeVoiceProfiler.twoVoices)])
        #expect(voices.failures.isEmpty)

        let md = try PipelineFixtures.text(.transcriptMarkdown, meeting.id, store)
        #expect(md.contains("**[00:00] Voice 1:** Hi, thanks for making time."))
        #expect(md.contains("**[01:41] Voice 2:** Does it beat the baseline"))
        #expect(md.contains("**[00:08] Me:** Sure."))
        let user = try #require(chat.requests.first?.messages[1].content)
        #expect(user.contains("[00:00] Voice 1: Hi, thanks for making time."))
        #expect(user.contains("Participants:\n- Voice 1 (not identified)\n- Me (the user)\n- Voice 2 (not identified)\n"))
        // The raw transcript keeps its track labels.
        #expect(try #require(try store.loadTranscript(id: meeting.id)).allSatisfy { [.me, .others].contains($0.speaker) })
    }

    @Test("An in-person meeting profiles the room, counting the user too")
    func inPersonRoom() async throws {
        let root = try TempRoot()
        let profiler = FakeVoiceProfiler(["mic.caf": .turns(FakeVoiceProfiler.twoVoices)])
        let (store, meeting, _) = try await Self.run(profiler, mode: .inPerson, in: root)
        #expect(meeting.status == .ready)
        #expect(profiler.calls == [.init(fileName: "mic.caf", expectedVoices: 3)])
        #expect(try store.loadVoices(id: meeting.id)?.tracks.map(\.track) == [.room])
        #expect(try PipelineFixtures.text(.transcriptMarkdown, meeting.id, store).contains("**[00:00] Voice 1:**"))
    }

    @Test("No attendees means no speaker-count hint")
    func noAttendeesNoHint() async throws {
        let root = try TempRoot()
        let profiler = FakeVoiceProfiler(["system.caf": .turns(FakeVoiceProfiler.twoVoices)])
        _ = try await Self.run(profiler, attendees: nil, in: root)
        #expect(profiler.calls == [.init(fileName: "system.caf", expectedVoices: nil)])
        let empty = FakeVoiceProfiler(["system.caf": .turns(FakeVoiceProfiler.twoVoices)])
        _ = try await Self.run(empty, attendees: [], in: try TempRoot())
        #expect(empty.calls == [.init(fileName: "system.caf", expectedVoices: nil)])
    }

    @Test("A diarisation failure is recorded and the meeting still summarises")
    func failureRecorded() async throws {
        let root = try TempRoot()
        let profiler = FakeVoiceProfiler(["system.caf": .error(DiarizationFailed())])
        let (store, meeting, _) = try await Self.run(profiler, in: root)
        #expect(meeting.status == .ready)
        #expect(meeting.errorMessage == nil)
        let voices = try #require(try store.loadVoices(id: meeting.id))
        #expect(voices.tracks.isEmpty)
        #expect(voices.failures == [VoiceFailure(track: .others, message: "The voice model could not be loaded.")])
        #expect(try PipelineFixtures.text(.transcriptMarkdown, meeting.id, store).contains("**[00:00] Others:** Hi"))
    }

    @Test("Guard: embeddings from another model than the profiler names are a failure, not voices")
    func guardModelMismatch() async throws {
        let root = try TempRoot()
        let wrong = [VoiceFixtures.turn(0, 100, 0, model: "other@1")]
        let profiler = FakeVoiceProfiler(["system.caf": .turns(wrong)])
        let (store, meeting, _) = try await Self.run(profiler, in: root)
        #expect(meeting.status == .ready)
        let voices = try #require(try store.loadVoices(id: meeting.id))
        #expect(voices.tracks.isEmpty)
        #expect(voices.failures.count == 1)
        #expect(voices.failures.first?.message.contains("other@1") == true)
    }

    @Test("Guard: cancelling during diarisation cancels the run")
    func guardCancellation() async throws {
        let root = try TempRoot()
        let profiler = FakeVoiceProfiler(["system.caf": .error(CancellationError())])
        await #expect(throws: CancellationError.self) { _ = try await Self.run(profiler, in: root) }
    }

    @Test("Without a profiler, voices.json is never written")
    func noProfilerNoFile() async throws {
        let root = try TempRoot()
        let (store, meeting, _) = try await Self.run(nil, in: root)
        #expect(meeting.status == .ready)
        #expect(try !PipelineFixtures.exists(.voicesJSON, meeting.id, store))
    }

    @Test("Summarise again uses the saved voices")
    func summariseAgainUsesVoices() async throws {
        let root = try TempRoot()
        let profiler = FakeVoiceProfiler(["system.caf": .turns(FakeVoiceProfiler.twoVoices)])
        let (store, meeting, _) = try await Self.run(profiler, in: root)
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let again = MeetingPipeline(store: store, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat,
                                    clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc)
        _ = try await again.summarizeAgain(id: meeting.id, settings: PipelineFixtures.settings)
        let user = try #require(chat.requests.first?.messages[1].content)
        #expect(user.contains("[01:41] Voice 2: Does it beat the baseline"))
    }

    @Test("Determinism: the same audio gives the same voices.json and transcript.md")
    func determinism() async throws {
        var outputs: [[String]] = []
        for _ in 0..<2 {
            let root = try TempRoot()
            let profiler = FakeVoiceProfiler(["system.caf": .turns(FakeVoiceProfiler.twoVoices.reversed())])
            let (store, meeting, _) = try await Self.run(profiler, in: root)
            outputs.append(try [MeetingFile.voicesJSON, .transcriptMarkdown].map {
                try PipelineFixtures.text($0, meeting.id, store)
            })
        }
        #expect(outputs[0] == outputs[1])
    }
}
