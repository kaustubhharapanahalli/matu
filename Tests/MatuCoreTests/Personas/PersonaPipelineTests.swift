import Foundation
import Testing
@testable import MatuCore

/// Functional tests: the pipeline fixture meeting end to end with personas.
@Suite("Personas: pipeline")
struct PersonaPipelineTests {
    struct Run {
        let store: MeetingStore
        let pipeline: MeetingPipeline
        let chat: PipelineFakeChat
        let meeting: Meeting
    }

    /// Processes the fixture call, then returns a pipeline whose chat answers
    /// one more summary.
    static func processed(_ root: TempRoot) async throws -> Run {
        let store = MeetingStore(root: root.url)
        let first = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p1 = MeetingPipeline(store: store, transcriber: try PipelineFakeTranscriber.callFixture(), chat: first,
                                 clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc)
        let meeting = try PipelineFixtures.create(PipelineFixtures.meeting(), in: store)
        let done = try await p1.process(id: meeting.id, settings: PipelineFixtures.settings)
        #expect(done.status == .ready)
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p2 = MeetingPipeline(store: store, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat,
                                 clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc)
        return Run(store: store, pipeline: p2, chat: chat, meeting: done)
    }

    /// Others → Priya (advisor) for the track; the second Others line → Sam.
    static func tag(_ run: Run) throws -> Int {
        try PersonaStore(root: run.store.root).save(try PersonaFixtures.book())
        let transcript = try #require(try run.store.loadTranscript(id: run.meeting.id))
        let line = transcript.indices.filter { transcript[$0].speaker == .others }[1]
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        try a.assign(lines: [line], to: "p-00000002", in: transcript)
        try run.store.saveSpeakerAssignments(a, id: run.meeting.id)
        return line
    }

    @Test("Functional: re-summarising a tagged meeting sends participants and persona-named lines")
    func summariseAgainWithPersonas() async throws {
        let root = try TempRoot()
        let run = try await Self.processed(root)
        _ = try Self.tag(run)
        let result = try await run.pipeline.summarizeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
        #expect(result.status == .ready)

        let user = try #require(run.chat.requests.first?.messages[1].content)
        #expect(user.contains("Participants:\n- Priya Raman (advisor)\n- Me (the user)\n- Sam Lee\n\nTranscript:\n"))
        #expect(user.contains("[00:00] Priya Raman: Hi, thanks for making time."))
        #expect(user.contains("[00:18] Sam Lee: Good. How do the numbers compare"))
        #expect(!user.contains("Advisor:"))

        let summary = try #require(try run.store.loadSummary(id: run.meeting.id))
        let actions = try #require(summary.sections.first { $0.title == "Action items" })
        #expect(actions.items.map(\.ownerPersonaID) == ["me", "me", "me", nil])   // "Advisor" names no participant

        let md = try PipelineFixtures.text(.transcriptMarkdown, run.meeting.id, run.store)
        #expect(md.contains("**[00:00] Priya Raman:** Hi, thanks for making time."))
        #expect(md.contains("**[00:18] Sam Lee:** Good. How do the numbers compare"))
        // The raw transcript is never touched.
        let raw = try #require(try run.store.loadTranscript(id: run.meeting.id))
        #expect(raw.allSatisfy { [.me, .others].contains($0.speaker) })
    }

    @Test("An untagged meeting's prompt has no participants list")
    func untaggedPromptUnchanged() async throws {
        let root = try TempRoot()
        let run = try await Self.processed(root)
        _ = try await run.pipeline.summarizeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
        let user = try #require(run.chat.requests.first?.messages[1].content)
        #expect(!user.contains("Participants:"))
        #expect(user.contains("[00:00] Others: Hi, thanks for making time."))
    }

    @Test("Transcribe again keeps track tags and drops line tags that no longer match")
    func transcribeAgainPrunesStaleLines() async throws {
        let root = try TempRoot()
        let run = try await Self.processed(root)
        let line = try Self.tag(run)
        var a = try #require(try run.store.loadSpeakerAssignments(id: run.meeting.id))
        let transcript = try #require(try run.store.loadTranscript(id: run.meeting.id))
        // Pretend the line was tagged on an earlier transcript.
        try a.assign(lines: [line], to: nil, in: transcript)
        var old = transcript
        old[line].start += 1
        try a.assign(lines: [line], to: "p-00000002", in: old)
        try run.store.saveSpeakerAssignments(a, id: run.meeting.id)

        let result = try await run.pipeline.transcribeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
        #expect(result.status == .ready)
        let after = try #require(try run.store.loadSpeakerAssignments(id: run.meeting.id))
        #expect(after.tracks == [.others: "p-00000001"])
        #expect(after.lines.isEmpty)
    }

    @Test("Guard: an assignment naming an unknown persona fails the run and keeps the old summary")
    func guardUnknownPersona() async throws {
        let root = try TempRoot()
        let run = try await Self.processed(root)
        let before = try Data(contentsOf: try run.store.url(for: .summaryJSON, meetingID: run.meeting.id))
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-deleted")
        try run.store.saveSpeakerAssignments(a, id: run.meeting.id)
        let result = try await run.pipeline.summarizeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("p-deleted") == true)
        #expect(run.chat.requests.isEmpty)
        #expect(try Data(contentsOf: try run.store.url(for: .summaryJSON, meetingID: run.meeting.id)) == before)
    }

    @Test("Guard: a newer speakers.json fails the run, naming the versions")
    func guardNewerSpeakersFile() async throws {
        let root = try TempRoot()
        let run = try await Self.processed(root)
        try Data(#"{"schemaVersion":9}"#.utf8).write(to: try run.store.url(for: .speakersJSON, meetingID: run.meeting.id))
        let result = try await run.pipeline.summarizeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("schemaVersion 9") == true)
        #expect(run.chat.requests.isEmpty)
    }

    @Test("Guard: a corrupt personas.json fails the run and is left untouched")
    func guardCorruptPersonas() async throws {
        let root = try TempRoot()
        let run = try await Self.processed(root)
        let url = PersonaStore(root: run.store.root).fileURL
        try Data("{oops".utf8).write(to: url)
        let result = try await run.pipeline.summarizeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("personas.json") == true)
        #expect(try Data(contentsOf: url) == Data("{oops".utf8))
    }

    @Test("Determinism: a tagged meeting gives byte-identical summary and transcript files")
    func determinism() async throws {
        var outputs: [[Data]] = []
        for _ in 0..<2 {
            let root = try TempRoot()
            let run = try await Self.processed(root)
            _ = try Self.tag(run)
            _ = try await run.pipeline.summarizeAgain(id: run.meeting.id, settings: PipelineFixtures.settings)
            outputs.append(try [MeetingFile.summaryJSON, .summaryMarkdown, .transcriptMarkdown, .speakersJSON].map {
                try Data(contentsOf: try run.store.url(for: $0, meetingID: run.meeting.id))
            })
        }
        #expect(outputs[0] == outputs[1])
    }
}
