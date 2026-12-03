import Foundation
import Testing
@testable import MatuCore

@Suite("Pipeline: functional, determinism and live")
struct PipelineFunctionalTests {
    private static func run(root: TempRoot) async throws -> (MeetingStore, Meeting, UpdateLog) {
        let store = MeetingStore(root: root.url)
        let pipeline = MeetingPipeline(store: store, transcriber: try PipelineFakeTranscriber.callFixture(),
                                       chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]),
                                       clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc)
        let meeting = try PipelineFixtures.create(PipelineFixtures.meeting(), in: store)
        let log = UpdateLog()
        let result = try await pipeline.process(id: meeting.id, settings: PipelineFixtures.settings, onUpdate: log.record)
        return (store, result, log)
    }

    @Test("Functional: a call's mic and system tracks become transcript.md and summary.md, status ready")
    func callToSummaryOnDisk() async throws {
        let root = try TempRoot()
        let (store, result, log) = try await Self.run(root: root)

        #expect(result.status == .ready)
        #expect(log.statuses == [.transcribing, .summarizing, .ready])
        // Each update was saved before it was reported.
        #expect(log.meetings.last == (try store.load(id: result.id)))

        let transcriptMD = try PipelineFixtures.text(.transcriptMarkdown, result.id, store)
        #expect(transcriptMD.hasPrefix("# Advisor sync\n\n2026-11-30 00:53\n"))
        #expect(transcriptMD.contains("**[00:00] Advisor:** Hi, thanks for making time."))
        #expect(transcriptMD.contains("**[00:08] Me:** Sure. I finished the baseline runs"))

        let summaryMD = try PipelineFixtures.text(.summaryMarkdown, result.id, store)
        let summary = try #require(try store.loadSummary(id: result.id))
        #expect(summaryMD == SummaryRenderer.markdown(summary, title: "Advisor sync"))
        for section in BuiltInTemplates.oneToOne.sections {
            #expect(summaryMD.contains("## \(section)\n"))
        }
        #expect(summaryMD.contains("_Summarised by fixture-model._"))
        #expect(try PipelineFixtures.exists(.micAudio, result.id, store))
        #expect(try PipelineFixtures.exists(.systemAudio, result.id, store))
    }

    @Test("Determinism: the same inputs give byte-identical transcript.md, transcript.json and summary.md")
    func determinism() async throws {
        let rootA = try TempRoot(), rootB = try TempRoot()
        let (storeA, a, _) = try await Self.run(root: rootA)
        let (storeB, b, _) = try await Self.run(root: rootB)
        for file in [MeetingFile.transcriptMarkdown, .transcriptJSON, .summaryMarkdown, .summaryJSON, .meetingJSON] {
            let dataA = try Data(contentsOf: try storeA.url(for: file, meetingID: a.id))
            let dataB = try Data(contentsOf: try storeB.url(for: file, meetingID: b.id))
            #expect(dataA == dataB, "\(file.fileName) differs between runs")
        }
    }

    // MARK: Live (MATU_LIVE=1)

    static let live = ProcessInfo.processInfo.environment["MATU_LIVE"] == "1"
    static let lmStudio = URL(string: "http://localhost:1234/v1")!
    static let liveModel = "google/gemma-4-e4b"

    @Test("Live: the pipeline summarises the fixture call with google/gemma-4-e4b; structure only",
          .enabled(if: live, "needs LM Studio at localhost:1234 with google/gemma-4-e4b; set MATU_LIVE=1"),
          .timeLimit(.minutes(10)))
    func livePipeline() async throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let fixture = try SummaryFixtures.transcript()
        let fake = PipelineFakeTranscriber([.me: .segments(fixture.filter { $0.speaker == .me }),
                                            .others: .segments(fixture.filter { $0.speaker == .others })])
        let pipeline = MeetingPipeline(store: store, transcriber: fake,
                                       chat: OpenAICompatibleClient(baseURL: Self.lmStudio),
                                       timeZone: PipelineFixtures.utc)
        let meeting = try PipelineFixtures.create(PipelineFixtures.meeting(duration: SummaryFixtures.duration), in: store)
        let log = UpdateLog()
        let settings = PipelineSettings(model: Self.liveModel, contextTokens: 8000)
        let result = try await pipeline.process(id: meeting.id, settings: settings, onUpdate: log.record)

        print("live pipeline status:", result.status, result.errorMessage ?? "")
        #expect(result.status == .ready, "\(result.errorMessage ?? "")")
        #expect(log.statuses == [.transcribing, .summarizing, .ready])
        let summary = try #require(try store.loadSummary(id: meeting.id))
        #expect(summary.sections.map(\.title) == BuiltInTemplates.oneToOne.sections)
        let times = summary.sections.flatMap(\.items).compactMap(\.time) + summary.filledNotes.compactMap(\.note.time)
        #expect(times.allSatisfy { $0 >= 0 && $0 <= SummaryFixtures.duration })
        let md = try PipelineFixtures.text(.summaryMarkdown, meeting.id, store)
        print("live summary.md:\n" + md)
    }
}
