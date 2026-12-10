import Foundation
import Synchronization

/// What the pipeline needs from the user's settings for one run.
public struct PipelineSettings: Codable, Hashable, Sendable {
    /// Model id as listed by the server's `/v1/models`. Never substituted.
    public var model: String
    /// The model's context window in tokens, from the Settings screen.
    public var contextTokens: Int
    /// Transcription language, e.g. `en_US`. Never silently changed.
    public var localeIdentifier: String
    /// Template used when the meeting has no `templateID` of its own.
    public var defaultTemplateID: String

    /// - Parameters:
    ///   - model: Model id, exactly as the server lists it.
    ///   - contextTokens: The model's context window, in tokens.
    ///   - localeIdentifier: Transcription language, e.g. `en_US`.
    ///   - defaultTemplateID: Template for meetings that have none.
    public init(model: String, contextTokens: Int = 8000,
                localeIdentifier: String = "en_US", defaultTemplateID: String = "general") {
        self.model = model
        self.contextTokens = contextTokens
        self.localeIdentifier = localeIdentifier
        self.defaultTemplateID = defaultTemplateID
    }
}

/// Errors the pipeline throws itself. Speech and model failures are not
/// thrown: they end the run in status `failed` with a reason.
public enum PipelineError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A run for this meeting is already in progress in this pipeline. Runs
    /// for one meeting never interleave; wait for the first to finish.
    case alreadyRunning(id: String)
    /// `deleteExpiredAudio` was given zero or a negative number of days.
    case invalidRetentionDays(Int)

    /// A plain sentence for the user.
    public var description: String {
        switch self {
        case .alreadyRunning(let id):
            return "Meeting \(id) is already being processed; wait for that run to finish."
        case .invalidRetentionDays(let days):
            return "Audio must be kept for at least 1 day (got \(days)); nothing was deleted."
        }
    }
}

/// Turns a recorded or imported meeting into a transcript and a summary:
/// `recording → transcribing → summarizing → ready`, or `failed` with a
/// reason. Every status change is saved to `meeting.json` before `onUpdate`
/// is called, so the library can show progress and a crash leaves an honest
/// status on disk.
///
/// ```swift
/// let pipeline = MeetingPipeline(store: store, transcriber: AppleSpeechTranscriber(),
///                                chat: OpenAICompatibleClient(baseURL: settings.baseURL!))
/// let meeting = try await pipeline.process(id: id, settings: settings.pipelineSettings) { m in
///     print(m.status)            // transcribing, summarizing, ready (or failed)
/// }
/// ```
public final class MeetingPipeline: Sendable {
    /// The store the pipeline reads meetings from and writes results to.
    public let store: MeetingStore
    private let transcriber: any SpeechTranscribing
    private let chat: any ChatModel
    private let templates: [SummaryTemplate]
    private let clock: any Clock
    private let timeZone: TimeZone
    private let voiceProfiler: (any VoiceProfiling)?
    private let contextPreparer: (any ModelContextPreparing)?
    /// Ids with a run in progress. Guards against two runs for one meeting.
    private let running = Mutex<Set<String>>([])

    /// - Parameters:
    ///   - store: Where meetings are read and written.
    ///   - transcriber: Speech-to-text, one audio file at a time.
    ///   - chat: The local chat model server.
    ///   - templates: Summary templates the meeting's `templateID` may name.
    ///   - clock: The current time, for audio retention.
    ///   - timeZone: Zone the date in `transcript.md` is written in.
    ///   - voiceProfiler: Splits the Others or Room track into voices;
    ///     `nil` when voice recognition is off.
    ///   - contextPreparer: Loads the model before each summary and reports
    ///     the context it really has (LM Studio and Ollama);
    ///     `nil` for servers with no loader (MLX and custom).
    public init(store: MeetingStore,
                transcriber: any SpeechTranscribing,
                chat: any ChatModel,
                templates: [SummaryTemplate] = BuiltInTemplates.all,
                clock: any Clock = SystemClock(),
                timeZone: TimeZone = .current,
                voiceProfiler: (any VoiceProfiling)? = nil,
                contextPreparer: (any ModelContextPreparing)? = nil) {
        self.store = store
        self.transcriber = transcriber
        self.chat = chat
        self.templates = templates
        self.clock = clock
        self.timeZone = timeZone
        self.voiceProfiler = voiceProfiler
        self.contextPreparer = contextPreparer
    }

    // MARK: - Runs

    /// Transcribes the meeting's audio files and summarises the result.
    ///
    /// A call is transcribed as two tracks, `mic.caf` as Me and `system.caf`
    /// as Others, and merged; in-person and imported meetings transcribe
    /// `mic.caf` as Room. Speech and model failures do not throw: they end in
    /// status `failed` with `errorMessage` set, and a transcript that was
    /// made is kept.
    ///
    /// - Parameters:
    ///   - id: The meeting to process.
    ///   - settings: Model, context size, language and default template.
    ///   - shouldSummarize: Asked once the transcript is saved. `false`
    ///     ends the run in `waitingToSummarize` without loading the model;
    ///     ``summarizeAgain(id:settings:templateID:onUpdate:)`` finishes it
    ///     later. By default the summary follows at once.
    ///   - onUpdate: Called after each status change has been saved.
    /// - Returns: The meeting as saved at the end: `ready`,
    ///   `waitingToSummarize` or `failed`.
    /// - Throws: `StoreError` when the meeting cannot be read or written;
    ///   ``PipelineError/alreadyRunning(id:)`` when a run for it is in
    ///   progress; `CancellationError` when the task is cancelled (the
    ///   meeting is first marked failed).
    @discardableResult
    public func process(id: String, settings: PipelineSettings,
                        shouldSummarize: @escaping @Sendable () async -> Bool = { true },
                        onUpdate: @escaping @Sendable (Meeting) -> Void = { _ in }) async throws -> Meeting {
        try claim(id)
        defer { release(id) }
        var meeting = try store.load(id: id)
        return try await guarded(&meeting, settings: settings, onUpdate: onUpdate) { m in
            try await self.transcribeAndSummarize(&m, settings: settings, shouldSummarize: shouldSummarize,
                                                  onUpdate: onUpdate)
        }
    }

    /// Summarises again from the saved transcript ("Summarise again", or a
    /// different template or model). The audio is not read.
    ///
    /// - Parameters:
    ///   - id: The meeting.
    ///   - settings: Model, context size and default template.
    ///   - templateID: A template to use instead of the meeting's; it is
    ///     saved on the meeting. `nil` keeps the meeting's own.
    ///   - onUpdate: Called after each status change has been saved.
    /// - Returns: The meeting as saved at the end: `ready` or `failed`. A
    ///   meeting with no `transcript.json` fails with a reason.
    /// - Throws: As ``process(id:settings:onUpdate:)``.
    @discardableResult
    public func summarizeAgain(id: String, settings: PipelineSettings, templateID: String? = nil,
                               onUpdate: @escaping @Sendable (Meeting) -> Void = { _ in }) async throws -> Meeting {
        try claim(id)
        defer { release(id) }
        var meeting = try store.load(id: id)
        if let templateID { meeting.templateID = templateID }
        return try await guarded(&meeting, settings: settings, onUpdate: onUpdate) { m in
            guard let transcript = try self.store.loadTranscript(id: id) else {
                throw RunFailure("This meeting has no transcript to summarise; choose Transcribe again.")
            }
            if m.duration <= 0 { m.duration = Self.end(of: transcript) }
            guard Self.hasSpeech(transcript) else { throw RunFailure(Self.noSpeech) }
            // An unreadable voices.json only costs the voice names; the
            // Who spoke sheet reports it.
            let speakers = try self.speakers(of: m, transcript: transcript,
                                             voices: try? self.store.loadVoices(id: id))
            try self.store.writeText(self.transcriptMarkdown(m, transcript, speakers), to: .transcriptMarkdown, id: id)
            try await self.summarize(&m, transcript: transcript, speakers: speakers, settings: settings,
                                     onUpdate: onUpdate)
        }
    }

    /// Runs the whole pipeline again from the audio ("Transcribe again"),
    /// for example after a failed or interrupted run. The same as
    /// ``process(id:settings:onUpdate:)``; transcript and summary are
    /// replaced when the new run makes them.
    ///
    /// - Parameters:
    ///   - id: The meeting.
    ///   - settings: Model, context size, language and default template.
    ///   - onUpdate: Called after each status change has been saved.
    /// - Returns: The meeting as saved at the end: `ready` or `failed`.
    /// - Throws: As ``process(id:settings:onUpdate:)``.
    @discardableResult
    public func transcribeAgain(id: String, settings: PipelineSettings,
                                onUpdate: @escaping @Sendable (Meeting) -> Void = { _ in }) async throws -> Meeting {
        try await process(id: id, settings: settings, onUpdate: onUpdate)
    }

    // MARK: - Maintenance

    /// At launch: meetings left in `recording`, `transcribing` or
    /// `summarizing` by a quit or crash become `failed` with a reason. Audio
    /// is never deleted. Meetings with a run in progress in this pipeline are
    /// skipped, so call it once at launch, before any run starts.
    ///
    /// - Returns: The meetings that were changed, as saved.
    /// - Throws: `StoreError` when the meetings folder or a meeting cannot be
    ///   read or written. Folders `list()` cannot read are left alone.
    public func recoverInterrupted() throws -> [Meeting] {
        let busy = running.withLock { $0 }
        var changed: [Meeting] = []
        for var meeting in try store.list().meetings where !busy.contains(meeting.id) {
            switch meeting.status {
            case .recording:
                let hasAudio = try [MeetingFile.micAudio, .systemAudio].contains { try exists($0, meeting.id) }
                meeting.errorMessage = hasAudio
                    ? "Recording was interrupted"
                    : "Recording was interrupted; no audio was saved"
            case .transcribing, .summarizing:
                meeting.errorMessage = "Interrupted; run again"
            case .ready, .failed, .waitingToSummarize:
                continue
            }
            meeting.status = .failed
            try store.save(meeting)
            changed.append(meeting)
        }
        return changed
    }

    /// Deletes `mic.caf` and `system.caf` of `ready` meetings created more
    /// than `days` days ago (by the injected clock). Transcripts, notes and
    /// summaries are kept. A meeting without `transcript.json`, or with a run
    /// in progress, keeps its audio.
    ///
    /// - Parameter days: Keep audio this many days; at least 1.
    /// - Returns: The ids of meetings whose audio was deleted, sorted.
    /// - Throws: ``PipelineError/invalidRetentionDays(_:)`` for `days <= 0`,
    ///   before anything is touched; `StoreError` when listing or deleting fails.
    @discardableResult
    public func deleteExpiredAudio(olderThanDays days: Int) throws -> [String] {
        guard days > 0 else { throw PipelineError.invalidRetentionDays(days) }
        let cutoff = clock.now().addingTimeInterval(-Double(days) * 86_400)
        let busy = running.withLock { $0 }
        var touched: [String] = []
        for meeting in try store.list().meetings
        where meeting.status == .ready && meeting.createdAt < cutoff && !busy.contains(meeting.id) {
            guard try exists(.transcriptJSON, meeting.id) else { continue }
            if try !store.deleteAudio(id: meeting.id).isEmpty { touched.append(meeting.id) }
        }
        return touched.sorted()
    }

    // MARK: - Stages

    private static let noSpeech = "No speech found"

    /// A reason a run failed, shown to the user as `errorMessage`.
    private struct RunFailure: Error {
        var message: String
        init(_ message: String) { self.message = message }
    }

    /// Runs `body`, turning speech, transcript and model failures into a
    /// saved `failed` status. Store errors and cancellation also mark the
    /// meeting failed (where the store allows) and are then rethrown.
    private func guarded(_ meeting: inout Meeting, settings: PipelineSettings,
                         onUpdate: @Sendable (Meeting) -> Void,
                         _ body: (inout Meeting) async throws -> Void) async throws -> Meeting {
        do {
            try await body(&meeting)
            return meeting
        } catch let error as StoreError {
            meeting.status = .failed
            meeting.errorMessage = error.description
            if (try? store.save(meeting)) != nil { onUpdate(meeting) }
            throw error
        } catch is CancellationError {
            meeting.status = .failed
            meeting.errorMessage = "Cancelled; run again"
            if (try? store.save(meeting)) != nil { onUpdate(meeting) }
            throw CancellationError()
        } catch {
            meeting.status = .failed
            meeting.errorMessage = Self.message(for: error, settings: settings)
            try store.save(meeting)
            onUpdate(meeting)
            return meeting
        }
    }

    private func setStatus(_ status: MeetingStatus, _ meeting: inout Meeting,
                           onUpdate: @Sendable (Meeting) -> Void) throws {
        meeting.status = status
        meeting.errorMessage = nil
        try store.save(meeting)
        onUpdate(meeting)
    }

    private func transcribeAndSummarize(_ meeting: inout Meeting, settings: PipelineSettings,
                                        shouldSummarize: @Sendable () async -> Bool,
                                        onUpdate: @Sendable (Meeting) -> Void) async throws {
        try setStatus(.transcribing, &meeting, onUpdate: onUpdate)
        let id = meeting.id
        let locale = Locale(identifier: settings.localeIdentifier)

        // Check every file the mode needs before transcribing any of them.
        let mic = try store.url(for: .micAudio, meetingID: id)
        guard try exists(.micAudio, id) else {
            throw RunFailure("The microphone recording (mic.caf) is missing, so there is nothing to transcribe.")
        }
        let transcript: [TranscriptSegment]
        let voices: MeetingVoices?
        switch meeting.mode {
        case .call:
            let system = try store.url(for: .systemAudio, meetingID: id)
            guard try exists(.systemAudio, id) else {
                throw RunFailure("The call's system audio (system.caf) is missing. A call is never transcribed "
                                 + "from the microphone alone, because it would leave out everyone else.")
            }
            // One track after the other, not both at once: the run takes
            // longer, but the Mac carries half the load and stays usable for
            // the user's other work.
            // Voices first, so each line can be cut where the speaker changes.
            voices = try await profileVoices(meeting)
            let meSegments = try await transcribe(mic, speaker: .me, locale: locale)
            let otherSegments = try await transcribe(system, speaker: .others, locale: locale,
                                                     splitAt: Self.changes(in: voices, track: .others))
            transcript = try TranscriptMerger.validated(mic: meSegments, system: otherSegments)
        case .inPerson, .imported:
            voices = try await profileVoices(meeting)
            let room = try await transcribe(mic, speaker: .room, locale: locale,
                                            splitAt: Self.changes(in: voices, track: .room))
            transcript = try TranscriptMerger.validated(mic: room, system: [])
        }

        try store.saveTranscript(transcript, id: id)
        let speakers = try speakers(of: meeting, transcript: transcript, voices: voices)
        try store.writeText(transcriptMarkdown(meeting, transcript, speakers), to: .transcriptMarkdown, id: id)
        if meeting.duration <= 0 {
            meeting.duration = Self.end(of: transcript)
            try store.save(meeting)
        }
        guard Self.hasSpeech(transcript) else { throw RunFailure(Self.noSpeech) }
        guard await shouldSummarize() else {
            try setStatus(.waitingToSummarize, &meeting, onUpdate: onUpdate)
            return
        }
        try await summarize(&meeting, transcript: transcript, speakers: speakers, settings: settings, onUpdate: onUpdate)
    }

    /// Splits the Others track of a call, or the Room track, into voices and
    /// saves `voices.json`. A failure is recorded in the file and
    /// never fails the run; only cancellation and store errors propagate.
    /// - Returns: The voices; `nil` when voice recognition is off.
    private func profileVoices(_ meeting: Meeting) async throws -> MeetingVoices? {
        guard let profiler = voiceProfiler else { return nil }
        let (track, file): (Speaker, MeetingFile) = meeting.mode == .call ? (.others, .systemAudio) : (.room, .micAudio)
        // Exact when the user said who was there; else the calendar's bound.
        let count = Roster.voiceCount(for: meeting, track: track)
        var voices = MeetingVoices(model: profiler.modelID, tracks: [], failures: [])
        do {
            let turns = try await profiler.turns(in: try store.url(for: file, meetingID: meeting.id),
                                                 voices: count)
            let found = MeetingVoices(model: profiler.modelID, tracks: [TrackVoices(track: track, turns: turns)],
                                      failures: [])
            do {
                try MeetingVoices.validate(found)
                voices = found
            } catch let invalid as MeetingVoices.Invalid {
                voices.failures = [VoiceFailure(track: track, message: "The voice model's answer was unusable: \(invalid)")]
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as StoreError {
            throw error
        } catch {
            voices.failures = [VoiceFailure(track: track, message: String(describing: error))]
        }
        try store.saveVoices(voices, id: meeting.id)
        return voices
    }

    /// The meeting's speaker tags and the persona book. Line tags
    /// made on an earlier transcript are dropped from `speakers.json` (track
    /// tags are kept), so "Transcribe again" never leaves tags on the wrong line.
    private func speakers(of meeting: Meeting, transcript: [TranscriptSegment], voices: MeetingVoices?) throws
        -> (assignments: SpeakerAssignments?, book: PersonaBook, voices: MeetingVoices?) {
        do {
            let book = try PersonaStore(root: store.root).load()
            var assignments = try store.loadSpeakerAssignments(id: meeting.id)
            if let a = assignments {
                let pruned = a.droppingStaleLines(for: transcript)
                if pruned != a {
                    try store.saveSpeakerAssignments(pruned, id: meeting.id)
                    assignments = pruned
                }
            }
            return (assignments, book, voices)
        } catch let error as PersonaError {
            throw RunFailure(error.description)
        } catch StoreError.corrupt(_, .speakersJSON, let reason) {
            throw RunFailure("The speaker tags (speakers.json) could not be read: \(reason). "
                             + "Fix the file, or delete it to summarise without speaker tags.")
        }
    }

    private func summarize(_ meeting: inout Meeting, transcript: [TranscriptSegment],
                           speakers: (assignments: SpeakerAssignments?, book: PersonaBook, voices: MeetingVoices?),
                           settings: PipelineSettings, onUpdate: @Sendable (Meeting) -> Void) async throws {
        let templateID = meeting.templateID ?? settings.defaultTemplateID
        guard let chosen = templates.first(where: { $0.id == templateID }) else {
            let known = templates.map { "\"\($0.id)\"" }.joined(separator: ", ")
            throw RunFailure("The summary template \"\(templateID)\" does not exist (known: \(known)). "
                             + "Choose a template and Summarise again.")
        }
        // A meeting in a mixed language asks for English notes.
        let template = TranscriptionLanguage.template(chosen, for: settings.localeIdentifier)
        let attribution = SpeakerAttribution(meeting: meeting, transcript: transcript,
                                             assignments: speakers.assignments, book: speakers.book,
                                             voices: speakers.voices)
        do { try attribution.validate() } catch let problem as PersonaError {
            throw RunFailure("The speaker tags of this meeting cannot be used: \(problem.description)")
        }
        try setStatus(.summarizing, &meeting, onUpdate: onUpdate)
        let notes = try store.loadNotes(id: meeting.id) ?? []
        // Plan for the context the server actually has, not only the setting:
        // the server may load the model with less.
        let context = try await contextPreparer?.prepare(model: settings.model,
                                                         contextTokens: settings.contextTokens)
            ?? settings.contextTokens
        // Free the model's memory as soon as the model is done with, whether
        // the summary worked or not; only a successful prepare holds a use.
        let summary: Summary
        do {
            summary = try await Summarizer(chat: chat, model: settings.model)
                .summarize(segments: transcript, notes: notes, template: template,
                           duration: meeting.duration, contextTokens: context,
                           attribution: attribution)
        } catch {
            await contextPreparer?.release(model: settings.model, after: .zero)
            throw error
        }
        await contextPreparer?.release(model: settings.model, after: .zero)
        meeting.title = Meeting.titleAfterSummary(meeting, generated: summary.title)
        try store.saveSummary(summary, markdown: SummaryRenderer.markdown(summary, title: meeting.title),
                              id: meeting.id)
        meeting.summaryModel = summary.model
        try setStatus(.ready, &meeting, onUpdate: onUpdate)
    }

    /// Where the voice changes on `track`; none when it was not split into voices.
    static func changes(in voices: MeetingVoices?, track: Speaker) -> [Double] {
        VoiceBoundaries.times(in: voices?.turns(on: track) ?? [])
    }

    private func transcribe(_ file: URL, speaker: Speaker, locale: Locale,
                            splitAt: [Double] = []) async throws -> [TranscriptSegment] {
        do {
            return try await transcriber.transcribe(file: file, speaker: speaker, locale: locale, splitAt: splitAt)
        } catch TranscriptionError.unreadableAudio(let why) {
            throw RunFailure("The audio file \(file.lastPathComponent) could not be read: \(why)")
        }
    }

    private func transcriptMarkdown(_ meeting: Meeting, _ transcript: [TranscriptSegment],
                                    _ speakers: (assignments: SpeakerAssignments?, book: PersonaBook,
                                                 voices: MeetingVoices?)) -> String {
        MeetingTranscript.markdown(meeting: meeting, transcript: transcript, assignments: speakers.assignments,
                                   book: speakers.book, voices: speakers.voices, timeZone: timeZone)
    }

    // MARK: - Helpers

    private func exists(_ file: MeetingFile, _ id: String) throws -> Bool {
        FileManager.default.fileExists(atPath: try store.url(for: file, meetingID: id).path)
    }

    private func claim(_ id: String) throws {
        let claimed = running.withLock { $0.insert(id).inserted }
        guard claimed else { throw PipelineError.alreadyRunning(id: id) }
    }

    private func release(_ id: String) {
        _ = running.withLock { $0.remove(id) }
    }

    private static func hasSpeech(_ transcript: [TranscriptSegment]) -> Bool {
        transcript.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func end(of transcript: [TranscriptSegment]) -> Double {
        transcript.map(\.end).max() ?? 0
    }

    /// A readable reason for a failed run, naming the model, server address
    /// or language involved.
    static func message(for error: Error, settings: PipelineSettings) -> String {
        let model = settings.model
        switch error {
        case let failure as RunFailure:
            return failure.message
        case let error as TranscriptionError:
            switch error {
            case .modelNotInstalled(let locale):
                return "The speech model for \(locale) is not installed on this Mac. "
                    + "Download it in Settings, then choose Transcribe again."
            case .unsupportedLocale(let locale):
                return "Speech recognition does not support \(locale) on this Mac. "
                    + "Choose another language in Settings."
            case .unreadableAudio(let why):
                return "An audio file could not be read: \(why)"
            }
        case let error as TranscriptError:
            switch error {
            case .invalidSegment(let track, let index, let reason):
                let source = track == .mic ? "microphone (mic.caf)" : "system audio (system.caf)"
                let why: String
                switch reason {
                case .nonFiniteTime: why = "a time is not a finite number"
                case .endBeforeStart: why = "it ends before it starts"
                case .negativeStart: why = "it starts before 00:00"
                }
                return "The transcriber returned an invalid segment \(index) for the \(source) track: \(why). "
                    + "No transcript was saved."
            case .invalidOptions(let field):
                return "Transcript merge options are invalid: \(field)"
            case .invalidWindow, .invalidNoteTime:
                return "The transcript could not be prepared: \(error)"
            }
        case let error as ChatModelError:
            switch error {
            case .serverUnreachable(let url):
                return "Could not reach the model server at \(url.absoluteString). "
                    + "Start it (LM Studio, Ollama or mlx_lm.server), then choose Summarise again."
            case .timedOut(let url, let seconds):
                return "The model server at \(url.absoluteString) did not answer within "
                    + "\(ErrorMessages.waitDescription(seconds)) while running \"\(model)\", so Matu stopped waiting. "
                    + "The model may be stuck repeating itself, or too slow for this Mac. "
                    + "Choose Summarise again, or choose a smaller model in Settings."
            case .answerCutOff(let maxTokens):
                let limit = maxTokens.map { "Matu's limit of \($0) tokens" } ?? "the server's token limit"
                return "The model \"\(model)\"'s answer reached \(limit) without finishing, so it was not used. "
                    + "The model may be repeating itself; choose Summarise again or choose another model in Settings."
            case .modelNotFound(let requested, let available):
                let served = available.isEmpty ? "no models" : available.joined(separator: ", ")
                return "The model server does not serve \"\(requested)\"; it serves \(served). "
                    + "Load that model in the server, or choose another in Settings."
            case .http(let status, let body):
                let excerpt = body.count > 500 ? String(body.prefix(500)) + "…" : body
                return "The model server answered HTTP \(status) for model \"\(model)\": \(excerpt)"
            case .badResponse(let why):
                return "The model server's answer for model \"\(model)\" could not be read: \(why)"
            case .contextExceeded(let serverContext):
                let size = serverContext.map { "\($0) tokens" } ?? "a smaller context than Matu planned for"
                return "The model server has \"\(model)\" loaded with \(size), and this meeting did not fit "
                    + "even after Matu split it to match. Load the model with a larger context in the server, "
                    + "or lower the context size in Settings, then choose Summarise again."
            case .loadFailed(let name, let tokens, let reason):
                return "The model server could not load \"\(name)\" with \(tokens) tokens of context: \(reason) "
                    + "Lower the context size in Settings (a larger context needs more memory), "
                    + "then choose Summarise again."
            }
        case let error as SummaryError:
            switch error {
            case .noSpeech:
                return noSpeech
            case .contextTooSmall:
                return "\(error.description) Raise the context size in Settings (and in the model server), "
                    + "or choose a model with a larger context."
            case .invalidOutput(let raw):
                return "The model \"\(model)\" did not return a valid summary, even after one correction. "
                    + "Its last answer was:\n\(raw)"
            default:
                return "The model \"\(model)\"'s summary was rejected: \(error.description)"
            }
        default:
            return "The run failed: \(String(describing: error))"
        }
    }
}
