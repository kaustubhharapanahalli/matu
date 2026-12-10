import Foundation
import Testing
@testable import MatuCore

private func makePipeline(_ root: TempRoot, transcriber: any SpeechTranscribing,
                          chat: any ChatModel,
                          clock: any Clock = FixedClock(PipelineFixtures.createdAt)) -> MeetingPipeline {
    MeetingPipeline(store: MeetingStore(root: root.url, trash: FolderTrash(folder: root.url.appendingPathComponent(".trash"))),
                    transcriber: transcriber, chat: chat, clock: clock, timeZone: PipelineFixtures.utc)
}

@Suite("Pipeline: process")
struct MeetingPipelineProcessTests {
    @Test("Call mode transcribes mic as Me and system as Others, in the settings' locale")
    func callModeSpeakersAndLocale() async throws {
        let root = try TempRoot()
        let fake = try PipelineFakeTranscriber.callFixture()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: fake, chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        var settings = PipelineFixtures.settings
        settings.localeIdentifier = "en_GB"
        try await p.process(id: m.id, settings: settings)

        #expect(Set(fake.calls.map { "\($0.fileName)=\($0.speaker.rawValue)" }) == ["mic.caf=me", "system.caf=others"])
        #expect(fake.calls.allSatisfy { $0.localeIdentifier == "en_GB" })
        let transcript = try #require(try p.store.loadTranscript(id: m.id))
        #expect(transcript.count == 30)
        #expect(transcript.map(\.start) == transcript.map(\.start).sorted())
    }

    @Test("A call's two tracks are transcribed one after the other, never at the same time")
    func callTracksOneAtATime() async throws {
        // Why: two transcriptions at once doubled the load on the Mac while
        // the user was working; a slower run is acceptable, a stalled Mac is not.
        let root = try TempRoot()
        let fake = try PipelineFakeTranscriber.callFixture()
        fake.delay = .milliseconds(100)
        let p = makePipeline(root, transcriber: fake,
                             chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
        try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(fake.calls.count == 2)
        #expect(fake.maxInFlight == 1)
    }

    @Test("When the schedule says wait, the run stops after transcription in waitingToSummarize and never calls the model")
    func holdsSummary() async throws {
        // Why: loading the summary model can push the user's apps into swap;
        // the summary waits for the time and free memory the user chose.
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
        let seen = StatusLog()

        let held = try await p.process(id: m.id, settings: PipelineFixtures.settings,
                                       shouldSummarize: { false }, onUpdate: { seen.append($0.status) })

        #expect(held.status == .waitingToSummarize)
        #expect(held.errorMessage == nil)
        #expect(seen.all == [.transcribing, .waitingToSummarize])
        #expect(try p.store.load(id: m.id).status == .waitingToSummarize)
        #expect(try p.store.loadTranscript(id: m.id)?.isEmpty == false)
        #expect(try p.store.loadSummary(id: m.id) == nil)
        #expect(chat.requests.isEmpty)

        let done = try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings)
        #expect(done.status == .ready)
        #expect(chat.requests.count == 1)
    }

    @Test("Guard: the schedule is asked only once a transcript exists; a failed transcription never waits")
    func gateAfterTranscript() async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: PipelineFakeChat([]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store, audio: [.micAudio])
        let asked = StatusLog()
        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings,
                                         shouldSummarize: { asked.append(.ready); return false })
        #expect(result.status == .failed)
        #expect(asked.all.isEmpty)
    }

    @Test("In-person and imported meetings transcribe the mic as Room and never read system audio",
          arguments: [CaptureMode.inPerson, .imported])
    func micOnlyModesAreRoom(mode: CaptureMode) async throws {
        let root = try TempRoot()
        let fake = PipelineFakeTranscriber([.room: .segments(try PipelineFixtures.mic())])
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: fake, chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(mode: mode), in: p.store, audio: [.micAudio])

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(fake.calls == [.init(fileName: "mic.caf", speaker: .room, localeIdentifier: "en_US")])
        #expect(result.status == .ready)
        #expect(try p.store.loadTranscript(id: m.id)?.allSatisfy { $0.speaker == .room } == true)
    }

    @Test("One attendee names Others in transcript.md; two attendees leave it as Others")
    func attendeeNaming() async throws {
        for (attendees, expected) in [(["Advisor"], "Advisor"), (["Ana", "Ben"], "Others")] {
            let root = try TempRoot()
            let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(),
                                 chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
            let m = try PipelineFixtures.create(PipelineFixtures.meeting(attendees: attendees), in: p.store)
            try await p.process(id: m.id, settings: PipelineFixtures.settings)
            let md = try PipelineFixtures.text(.transcriptMarkdown, m.id, p.store)
            #expect(md.contains("**[00:00] \(expected):** Hi, thanks for making time."))
            #expect(md.contains("**[00:08] Me:** Sure."))
        }
    }

    @Test("An imported meeting with duration 0 takes its duration from the transcript end")
    func importedDurationFromTranscript() async throws {
        let root = try TempRoot()
        let fake = PipelineFakeTranscriber([.room: .segments(try PipelineFixtures.mic())])
        let p = makePipeline(root, transcriber: fake,
                             chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(mode: .imported, duration: 0),
                                            in: p.store, audio: [.micAudio])
        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.duration == 290.8)
        #expect(try p.store.load(id: m.id).duration == 290.8)
    }

    @Test("A recorded duration is never overwritten from the transcript")
    func recordedDurationKept() async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(),
                             chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(duration: 300), in: p.store)
        #expect(try await p.process(id: m.id, settings: PipelineFixtures.settings).duration == 300)
    }

    @Test("The meeting's template wins; with none, the settings' default template is used")
    func templateChoice() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(templateID: nil), in: p.store)
        var settings = PipelineFixtures.settings
        settings.defaultTemplateID = "one-to-one"
        let result = try await p.process(id: m.id, settings: settings)
        #expect(result.status == .ready)
        #expect(try p.store.loadSummary(id: m.id)?.templateID == "one-to-one")
        let system = try #require(chat.requests.first?.messages.first?.content)
        #expect(system.contains("Feedback and advice"))
    }

    @Test("Summary is saved with the settings' model and context, and summaryModel is set")
    func summaryProvenance() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.summaryModel == "fixture-model")
        #expect(result.errorMessage == nil)
        #expect(chat.requests.map(\.model) == ["fixture-model"])
        #expect(chat.requests.allSatisfy { $0.temperature == 0 && $0.seed == 42 })
        let summary = try #require(try p.store.loadSummary(id: m.id))
        #expect(summary.filledNotes.count == 2)
    }

    @Test("A meeting that is not in the store throws StoreError.notFound")
    func unknownMeetingThrows() async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: PipelineFakeChat([]))
        await #expect(throws: StoreError.notFound(id: "nope")) {
            try await p.process(id: "nope", settings: PipelineFixtures.settings)
        }
    }

    @Test("A successful run clears an earlier errorMessage")
    func successClearsError() async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(),
                             chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
        var m = PipelineFixtures.meeting(status: .failed)
        m.errorMessage = "Recording was interrupted"
        try PipelineFixtures.create(m, in: p.store)
        let result = try await p.transcribeAgain(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .ready)
        #expect(result.errorMessage == nil)
    }

    @Test("A meeting in Kannada and English asks for English notes; an English meeting does not")
    func mixedLanguageNote() async throws {
        // Why: the speech model writes Kannada or Hindi words in Latin
        // letters; without the note the model may copy them into the notes
        // or treat them as misheard English.
        for (locale, expected) in [("kn_IN", true), ("en_US", false)] {
            let root = try TempRoot()
            let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
            let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
            let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
            var settings = PipelineFixtures.settings
            settings.localeIdentifier = locale
            try await p.process(id: m.id, settings: settings)
            let system = try #require(chat.requests.first?.messages.first { $0.role == .system }).content
            #expect(system.contains("Write the notes in English") == expected, "\(locale)")
            #expect(system.contains("Kannada and English") == expected, "\(locale)")
        }
    }
}

@Suite("Pipeline: guards")
struct MeetingPipelineGuardTests {
    @Test("Guard: a call without system.caf fails naming the file and is never transcribed as mic only")
    func callWithoutSystemAudio() async throws {
        let root = try TempRoot()
        let fake = try PipelineFakeTranscriber.callFixture()
        let chat = PipelineFakeChat([])
        let p = makePipeline(root, transcriber: fake, chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store, audio: [.micAudio])

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("system.caf") == true)
        #expect(fake.calls.isEmpty)
        #expect(chat.requests.isEmpty)
        #expect(try PipelineFixtures.exists(.transcriptJSON, m.id, p.store) == false)
        #expect(try p.store.load(id: m.id) == result)
    }

    @Test("Guard: a missing mic.caf fails naming the file", arguments: [CaptureMode.call, .inPerson, .imported])
    func missingMicAudio(mode: CaptureMode) async throws {
        let root = try TempRoot()
        let fake = try PipelineFakeTranscriber.callFixture()
        let p = makePipeline(root, transcriber: fake, chat: PipelineFakeChat([]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(mode: mode), in: p.store,
                                            audio: mode == .call ? [.systemAudio] : [])
        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("mic.caf") == true)
        #expect(fake.calls.isEmpty)
    }

    @Test("Guard: audio with no speech fails with \"No speech found\" and never calls the model")
    func noSpeech() async throws {
        let root = try TempRoot()
        let fake = PipelineFakeTranscriber([.me: .segments([]),
                                            .others: .segments([TranscriptSegment(start: 1, end: 2, speaker: .others, text: "   ")])])
        let chat = PipelineFakeChat([])
        let p = makePipeline(root, transcriber: fake, chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .failed)
        #expect(result.errorMessage == "No speech found")
        #expect(chat.requests.isEmpty)
        #expect(try PipelineFixtures.exists(.summaryJSON, m.id, p.store) == false)
        #expect(try PipelineFixtures.text(.transcriptMarkdown, m.id, p.store).contains(TranscriptRenderer.noSpeechLine))
    }

    @Test("Guard: an unknown template id fails naming it; no fallback, no model call, transcript kept")
    func unknownTemplate() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(templateID: "retro"), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("\"retro\"") == true)
        #expect(chat.requests.isEmpty)
        #expect(try p.store.loadTranscript(id: m.id)?.isEmpty == false)
        #expect(try PipelineFixtures.exists(.transcriptMarkdown, m.id, p.store))
    }

    @Test("A timed-out summary is not reported as an unreachable server")
    func timedOutMessage() {
        let url = URL(string: "http://localhost:11434/v1")!
        let text = MeetingPipeline.message(for: ChatModelError.timedOut(url, seconds: 600),
                                           settings: PipelineFixtures.settings)
        #expect(!WorkState.isOffline(text))
        #expect(text.contains("http://localhost:11434/v1") && text.contains("10 minutes"))
        #expect(text.contains("\"fixture-model\""))
    }

    @Test("A cut-off summary names the model and the token limit")
    func cutOffMessage() {
        let text = MeetingPipeline.message(for: ChatModelError.answerCutOff(maxTokens: 6666),
                                           settings: PipelineFixtures.settings)
        #expect(text.contains("\"fixture-model\"") && text.contains("6666") && text.contains("repeating"))
    }

    @Test("Guard: model server unreachable → transcript saved; status failed with the reason; Summarise again works")
    func serverUnreachableThenSummarizeAgain() async throws {
        let root = try TempRoot()
        let url = URL(string: "http://localhost:1234/v1")!
        let chat = PipelineFakeChat([.error(ChatModelError.serverUnreachable(url)),
                                     .text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let failed = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(failed.status == .failed)
        #expect(failed.errorMessage?.contains("http://localhost:1234/v1") == true)
        #expect(try p.store.loadTranscript(id: m.id)?.count == 30)
        #expect(try PipelineFixtures.exists(.transcriptMarkdown, m.id, p.store))
        #expect(try PipelineFixtures.exists(.summaryJSON, m.id, p.store) == false)

        let log = UpdateLog()
        let again = try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings, onUpdate: log.record)
        #expect(again.status == .ready)
        #expect(again.errorMessage == nil)
        #expect(log.statuses == [.summarizing, .ready])
        #expect(try PipelineFixtures.exists(.summaryMarkdown, m.id, p.store))
    }

    @Test("Guard: a model the server does not serve fails naming the model")
    func modelNotFound() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.error(ChatModelError.modelNotFound(requested: "fixture-model",
                                                                         available: ["google/gemma-4-e4b"]))])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("fixture-model") == true)
        #expect(result.errorMessage?.contains("google/gemma-4-e4b") == true)
    }

    @Test("Guard: speech model not installed fails naming the locale, with no transcript written")
    func speechModelNotInstalled() async throws {
        let root = try TempRoot()
        let fake = PipelineFakeTranscriber([.me: .error(TranscriptionError.modelNotInstalled(localeIdentifier: "en_US")),
                                            .others: .error(TranscriptionError.modelNotInstalled(localeIdentifier: "en_US"))])
        let chat = PipelineFakeChat([])
        let p = makePipeline(root, transcriber: fake, chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)

        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("en_US") == true)
        #expect(chat.requests.isEmpty)
        #expect(try PipelineFixtures.exists(.transcriptJSON, m.id, p.store) == false)
        #expect(try PipelineFixtures.exists(.micAudio, m.id, p.store))
    }

    @Test("Guard: a transcriber segment that breaks the contract fails the run instead of being saved")
    func invalidSegment() async throws {
        let root = try TempRoot()
        let fake = PipelineFakeTranscriber([.me: .segments([TranscriptSegment(start: 5, end: 2, speaker: .me, text: "Backwards")]),
                                            .others: .segments([])])
        let p = makePipeline(root, transcriber: fake, chat: PipelineFakeChat([]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("microphone") == true)
        #expect(try PipelineFixtures.exists(.transcriptJSON, m.id, p.store) == false)
    }

    @Test("Guard: model output invalid twice fails, keeps the raw output, and saves no summary")
    func invalidSummaryOutput() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text("not json"), .text("still not json")])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
        let result = try await p.process(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("fixture-model") == true)
        #expect(result.errorMessage?.contains("still not json") == true)
        #expect(chat.requests.count == 2)
        #expect(try PipelineFixtures.exists(.summaryJSON, m.id, p.store) == false)
        #expect(try p.store.loadTranscript(id: m.id)?.count == 30)
    }

    @Test("Guard: a context too small for the prompt fails naming the context size")
    func contextTooSmall() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)
        var settings = PipelineFixtures.settings
        settings.contextTokens = 100
        let result = try await p.process(id: m.id, settings: settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("100 tokens") == true)
        #expect(chat.requests.isEmpty)
    }

    @Test("Guard: Summarise again without a transcript fails with a reason and calls no model")
    func summarizeAgainWithoutTranscript() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(status: .failed), in: p.store)
        let result = try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .failed)
        #expect(result.errorMessage?.contains("no transcript") == true)
        #expect(chat.requests.isEmpty)
    }

    @Test("Summarise again with a template saves that template on the meeting")
    func summarizeAgainSavesTemplate() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(status: .ready, templateID: "general"), in: p.store)
        try p.store.saveTranscript(try TranscriptMerger.merge(mic: PipelineFixtures.mic(), system: PipelineFixtures.system()), id: m.id)

        let result = try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings, templateID: "one-to-one")

        #expect(result.status == .ready)
        #expect(result.templateID == "one-to-one")
        #expect(try p.store.load(id: m.id).templateID == "one-to-one")
        #expect(try p.store.loadSummary(id: m.id)?.templateID == "one-to-one")
    }

    @Test("Guard: two runs for the same meeting at once do not interleave; the second throws alreadyRunning",
          .timeLimit(.minutes(1)))
    func concurrentRunsRejected() async throws {
        let root = try TempRoot()
        let fake = try PipelineFakeTranscriber.callFixture(gated: true)
        let p = makePipeline(root, transcriber: fake,
                             chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(), in: p.store)

        let first = Task { try await p.process(id: m.id, settings: PipelineFixtures.settings) }
        let deadline = Date().addingTimeInterval(5)
        while fake.calls.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!fake.calls.isEmpty, "first run never reached the transcriber")

        await #expect(throws: PipelineError.alreadyRunning(id: m.id)) {
            try await p.process(id: m.id, settings: PipelineFixtures.settings)
        }
        await #expect(throws: PipelineError.alreadyRunning(id: m.id)) {
            try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings)
        }
        #expect(try p.store.load(id: m.id).status == .transcribing)

        fake.openGate()
        let result = try await first.value
        #expect(result.status == .ready)
        #expect(fake.calls.count == 2)

        // Once the first run is over, the meeting can be processed again.
        let chat2 = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p2 = MeetingPipeline(store: p.store, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat2)
        #expect(try await p2.process(id: m.id, settings: PipelineFixtures.settings).status == .ready)
    }

    @Test("Runs for different meetings may proceed at the same time",
          .timeLimit(.minutes(1)))
    func differentMeetingsRunTogether() async throws {
        let root = try TempRoot()
        let fake = try PipelineFakeTranscriber.callFixture(gated: true)
        let p = makePipeline(root, transcriber: fake, chat: PipelineFakeChat([
            .text(try PipelineFixtures.modelResponse()), .text(try PipelineFixtures.modelResponse())]))
        let a = try PipelineFixtures.create(PipelineFixtures.meeting(id: "2026-11-30_140000_aaaa"), in: p.store)
        let b = try PipelineFixtures.create(PipelineFixtures.meeting(id: "2026-11-30_140000_bbbb"), in: p.store)
        let ta = Task { try await p.process(id: a.id, settings: PipelineFixtures.settings) }
        let tb = Task { try await p.process(id: b.id, settings: PipelineFixtures.settings) }
        let deadline = Date().addingTimeInterval(5)
        // One call per meeting is waiting at the gate: each meeting's tracks
        // run one after the other, but the two meetings run together.
        while fake.calls.count < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(Set(fake.calls.map(\.speaker)) == [.me])
        #expect(fake.calls.count == 2)
        fake.openGate()
        #expect(try await ta.value.status == .ready)
        #expect(try await tb.value.status == .ready)
        #expect(fake.calls.count == 4)
    }
}

@Suite("Pipeline: recovery and retention")
struct MeetingPipelineMaintenanceTests {
    @Test("recoverInterrupted: recording → failed keeping audio; transcribing/summarizing → failed; waiting and others untouched")
    func recoverInterrupted() async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: PipelineFakeChat([]))
        let base = PipelineFixtures.createdAt
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "a_recording", status: .recording, createdAt: base), in: p.store)
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "b_noaudio", status: .recording, createdAt: base.addingTimeInterval(1)),
                                    in: p.store, audio: [])
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "c_transcribing", status: .transcribing, createdAt: base.addingTimeInterval(2)), in: p.store)
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "d_summarizing", status: .summarizing, createdAt: base.addingTimeInterval(3)), in: p.store)
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "e_ready", status: .ready, createdAt: base.addingTimeInterval(4)), in: p.store)
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "f_failed", status: .failed, createdAt: base.addingTimeInterval(5)), in: p.store)
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "g_waiting", status: .waitingToSummarize, createdAt: base.addingTimeInterval(6)), in: p.store)

        let changed = try p.recoverInterrupted()

        #expect(Set(changed.map(\.id)) == ["a_recording", "b_noaudio", "c_transcribing", "d_summarizing"])
        #expect(changed.allSatisfy { $0.status == .failed })
        #expect(try p.store.load(id: "a_recording").errorMessage == "Recording was interrupted")
        #expect(try p.store.load(id: "b_noaudio").errorMessage?.hasPrefix("Recording was interrupted") == true)
        #expect(try p.store.load(id: "c_transcribing").errorMessage == "Interrupted; run again")
        #expect(try p.store.load(id: "d_summarizing").errorMessage == "Interrupted; run again")
        #expect(try p.store.load(id: "e_ready").status == .ready)
        #expect(try p.store.load(id: "f_failed").errorMessage == nil)
        #expect(try p.store.load(id: "g_waiting").status == .waitingToSummarize)
        #expect(try PipelineFixtures.exists(.micAudio, "a_recording", p.store))
        #expect(try PipelineFixtures.exists(.systemAudio, "a_recording", p.store))
        #expect(try p.recoverInterrupted().isEmpty)
    }

    @Test("recoverInterrupted then transcribeAgain re-runs the whole pipeline on the kept audio")
    func recoverThenTranscribeAgain() async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(),
                             chat: PipelineFakeChat([.text(try PipelineFixtures.modelResponse())]))
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(status: .recording), in: p.store)
        _ = try p.recoverInterrupted()
        let result = try await p.transcribeAgain(id: m.id, settings: PipelineFixtures.settings)
        #expect(result.status == .ready)
    }

    @Test("deleteExpiredAudio deletes only audio of ready meetings older than the limit")
    func deleteExpiredAudio() async throws {
        let root = try TempRoot()
        let now = PipelineFixtures.createdAt.addingTimeInterval(30 * 86_400)
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(),
                             chat: PipelineFakeChat([]), clock: FixedClock(now))
        let old = now.addingTimeInterval(-15 * 86_400)
        let young = now.addingTimeInterval(-13 * 86_400)
        let segments = [TranscriptSegment(start: 0, end: 1, speaker: .me, text: "Hi")]
        let summary = Summary(templateID: "general", overview: "o", sections: [], filledNotes: [], model: "m")
        for (id, created, status) in [("old_ready", old, MeetingStatus.ready), ("young_ready", young, .ready),
                                      ("old_failed", old, .failed), ("old_recording", old, .recording)] {
            try PipelineFixtures.create(PipelineFixtures.meeting(id: id, status: status, createdAt: created), in: p.store)
            try p.store.saveTranscript(segments, id: id)
            try p.store.writeText("t", to: .transcriptMarkdown, id: id)
            try p.store.saveNotes([NoteLine(text: "n", time: 1)], markdown: "n", id: id)
            try p.store.saveSummary(summary, markdown: "s", id: id)
        }

        let touched = try p.deleteExpiredAudio(olderThanDays: 14)

        #expect(touched == ["old_ready"])
        #expect(try PipelineFixtures.exists(.micAudio, "old_ready", p.store) == false)
        #expect(try PipelineFixtures.exists(.systemAudio, "old_ready", p.store) == false)
        for file in [MeetingFile.meetingJSON, .transcriptJSON, .transcriptMarkdown, .notesJSON, .notesMarkdown,
                     .summaryJSON, .summaryMarkdown] {
            #expect(try PipelineFixtures.exists(file, "old_ready", p.store), "\(file.fileName) must be kept")
        }
        for id in ["young_ready", "old_failed", "old_recording"] {
            #expect(try PipelineFixtures.exists(.micAudio, id, p.store), "\(id) audio must be kept")
        }
        // Nothing left to delete: a second sweep touches nothing.
        #expect(try p.deleteExpiredAudio(olderThanDays: 14).isEmpty)
    }

    @Test("Guard: deleteExpiredAudio keeps audio of a ready meeting that has no transcript")
    func retentionNeedsTranscript() async throws {
        let root = try TempRoot()
        let now = PipelineFixtures.createdAt.addingTimeInterval(30 * 86_400)
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(),
                             chat: PipelineFakeChat([]), clock: FixedClock(now))
        try PipelineFixtures.create(PipelineFixtures.meeting(id: "ready_no_transcript", status: .ready), in: p.store)
        #expect(try p.deleteExpiredAudio(olderThanDays: 1).isEmpty)
        #expect(try PipelineFixtures.exists(.micAudio, "ready_no_transcript", p.store))
    }

    @Test("Guard: deleteExpiredAudio refuses zero or negative days", arguments: [0, -1])
    func retentionDaysGuard(days: Int) async throws {
        let root = try TempRoot()
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: PipelineFakeChat([]))
        try PipelineFixtures.create(PipelineFixtures.meeting(status: .ready), in: p.store)
        #expect(throws: PipelineError.invalidRetentionDays(days)) { try p.deleteExpiredAudio(olderThanDays: days) }
        #expect(try PipelineFixtures.exists(.micAudio, PipelineFixtures.meeting().id, p.store))
    }

    @Test("MeetingStore.deleteAudio removes only the audio files and reports which")
    func storeDeleteAudio() throws {
        let root = try TempRoot()
        let store = MeetingStore(root: root.url)
        let m = try PipelineFixtures.create(PipelineFixtures.meeting(mode: .inPerson), in: store, audio: [.micAudio])
        try store.saveTranscript([], id: m.id)
        #expect(try store.deleteAudio(id: m.id) == [.micAudio])
        #expect(try store.deleteAudio(id: m.id) == [])
        #expect(try PipelineFixtures.exists(.transcriptJSON, m.id, store))
        #expect(throws: StoreError.notFound(id: "missing")) { try store.deleteAudio(id: "missing") }
    }
}
/// the heading of summary.md, only where `Meeting.titleAfterSummary` allows.
@Suite("Pipeline: generated title")
struct PipelineTitleTests {
    static let generated = "Baselines, spectral gating and the workshop deadline"

    func run(title: String, calendar: String? = nil) async throws -> (Meeting, String) {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        var m = PipelineFixtures.meeting()
        m.title = title
        m.calendarEventID = calendar
        try PipelineFixtures.create(m, in: p.store)
        try await p.process(id: m.id, settings: PipelineFixtures.settings)
        return (try p.store.load(id: m.id), try PipelineFixtures.text(.summaryMarkdown, m.id, p.store))
    }

    @Test("A call still titled \"Zoom call\" takes the summary's title, in the meeting and in summary.md")
    func placeholderRenamed() async throws {
        let (m, md) = try await run(title: "Zoom call")
        #expect(m.status == .ready)
        #expect(m.title == Self.generated)
        #expect(md.hasPrefix("# \(Self.generated)\n"))
    }

    @Test("Guard: a title the user gave is kept")
    func userTitleKept() async throws {
        let (m, md) = try await run(title: "Advisor sync")
        #expect(m.title == "Advisor sync")
        #expect(md.hasPrefix("# Advisor sync\n"))
    }

    @Test("Guard: a calendar meeting keeps its title")
    func calendarKept() async throws {
        let (m, _) = try await run(title: "Call", calendar: "event-1")
        #expect(m.title == "Call")
    }

    @Test("Summarise again renames a meeting still called by a placeholder, and keeps a title the user typed")
    func again() async throws {
        let root = try TempRoot()
        let chat = PipelineFakeChat([.text(try PipelineFixtures.modelResponse()), .text(try PipelineFixtures.modelResponse()),
                                     .text(try PipelineFixtures.modelResponse())])
        let p = makePipeline(root, transcriber: try PipelineFakeTranscriber.callFixture(), chat: chat)
        var m = PipelineFixtures.meeting()
        m.title = "Advisor sync"
        try PipelineFixtures.create(m, in: p.store)
        try await p.process(id: m.id, settings: PipelineFixtures.settings)
        var placeholder = try p.store.load(id: m.id)
        placeholder.title = "Zoom call"      // as an older version left it
        try p.store.save(placeholder)
        #expect(try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings).title == Self.generated)
        var typed = try p.store.load(id: m.id)
        typed.title = "Weekly sync"
        try p.store.save(typed)
        #expect(try await p.summarizeAgain(id: m.id, settings: PipelineFixtures.settings).title == "Weekly sync")
    }
}

/// Collects values from `@Sendable` callbacks.
final class StatusLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [MeetingStatus] = []
    func append(_ s: MeetingStatus) { lock.withLock { items.append(s) } }
    var all: [MeetingStatus] { lock.withLock { items } }
}
