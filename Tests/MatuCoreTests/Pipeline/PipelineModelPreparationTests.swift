import Foundation
import Testing
@testable import MatuCore

/// A `ModelContextPreparing` that records its calls and answers from a script.
private final class FakePreparer: ModelContextPreparing, @unchecked Sendable {
    struct Call: Equatable { let model: String; let contextTokens: Int; let chatRequestsBefore: Int }
    struct Release: Equatable { let model: String; let idle: Duration; let chatRequestsBefore: Int }
    private let lock = NSLock()
    private var replies: [Result<Int, ChatModelError>]
    private var _calls: [Call] = []
    private var _releases: [Release] = []
    private let chat: PipelineFakeChat

    init(_ replies: [Result<Int, ChatModelError>], chat: PipelineFakeChat) {
        self.replies = replies
        self.chat = chat
    }

    var calls: [Call] { lock.withLock { _calls } }
    var releases: [Release] { lock.withLock { _releases } }

    func release(model: String, after idle: Duration) async {
        lock.withLock { _releases.append(Release(model: model, idle: idle, chatRequestsBefore: chat.requests.count)) }
    }

    func prepare(model: String, contextTokens: Int) async throws -> Int {
        let reply = lock.withLock {
            _calls.append(Call(model: model, contextTokens: contextTokens, chatRequestsBefore: chat.requests.count))
            return replies.removeFirst()
        }
        return try reply.get()
    }
}

private func makePipeline(_ root: TempRoot, chat: PipelineFakeChat, preparer: FakePreparer) throws -> MeetingPipeline {
    MeetingPipeline(store: MeetingStore(root: root.url, trash: FolderTrash(folder: root.url.appendingPathComponent(".trash"))),
                    transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat,
                    clock: FixedClock(PipelineFixtures.createdAt), timeZone: PipelineFixtures.utc,
                    contextPreparer: preparer)
}

/// The pipeline loads the model with enough context before summarising.
@Suite("Pipeline: model preparation")
struct PipelineModelPreparationTests {
    @Test("The model is prepared once, with the settings' model and context, before any chat request")
    func preparedBeforeSummarising() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let preparer = FakePreparer([.success(8000)], chat: chat)
        let p = try makePipeline(root, chat: chat, preparer: preparer)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .ready)
        #expect(preparer.calls == [.init(model: "fixture-model", contextTokens: 8000, chatRequestsBefore: 0)])
        #expect(chat.requests.count == 1)
    }

    @Test("The summary is planned for the context the server loaded, not the one in Settings")
    func plansWithPreparedContext() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([])
        let preparer = FakePreparer([.success(300)], chat: chat)
        let p = try makePipeline(root, chat: chat, preparer: preparer)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        // 300 tokens cannot hold the prompt; the failure names 300, so 300 is what was planned for.
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("300 tokens") == true)
        #expect(chat.requests.isEmpty)
    }

    @Test("Guard: a refused load fails the run with the server's reason, keeps the transcript, calls no model; Summarise again works")
    func loadFailedThenSummariseAgain() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let refused = ChatModelError.loadFailed(model: "fixture-model", contextTokens: 8000,
                                                reason: "insufficient system resources")
        let preparer = FakePreparer([.failure(refused), .success(8000)], chat: chat)
        let p = try makePipeline(root, chat: chat, preparer: preparer)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let failed = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(failed.status == .failed)
        let message = try #require(failed.errorMessage)
        #expect(message.contains("fixture-model") && message.contains("8000 tokens")
                && message.contains("insufficient system resources"))
        #expect(chat.requests.isEmpty)
        #expect(try p.store.loadTranscript(id: m.id)?.count == 30)

        let again = try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings)
        #expect(again.status == .ready)
        #expect(preparer.calls.count == 2)
        // The refused load held no use, so only the successful run releases.
        #expect(preparer.releases.count == 1)
    }

    @Test("After the summary is saved, the model is released at once, after the last chat request")
    func releasedAfterSummary() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let preparer = FakePreparer([.success(8000)], chat: chat)
        let p = try makePipeline(root, chat: chat, preparer: preparer)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .ready)
        #expect(preparer.releases == [.init(model: "fixture-model", idle: .zero, chatRequestsBefore: 1)])
    }

    @Test("Guard: a summary that fails at the model still releases the model")
    func releasedAfterFailedSummary() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.error(ChatModelError.http(status: 500, body: "boom"))])
        let preparer = FakePreparer([.success(8000)], chat: chat)
        let p = try makePipeline(root, chat: chat, preparer: preparer)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .failed)
        #expect(preparer.releases == [.init(model: "fixture-model", idle: .zero, chatRequestsBefore: 1)])
    }

    @Test("Guard: a load that fails holds nothing, so nothing is released")
    func failedLoadReleasesNothing() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([])
        let refused = ChatModelError.loadFailed(model: "fixture-model", contextTokens: 8000, reason: "no memory")
        let preparer = FakePreparer([.failure(refused)], chat: chat)
        let p = try makePipeline(root, chat: chat, preparer: preparer)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        _ = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(preparer.releases.isEmpty)
    }
}
