import Foundation

// Shared contracts. Every block builds against these types; none of them is
// owned by a single block. Change them only deliberately: a change here is a
// change to every block that uses it. See docs/DEVELOPMENT.md, "Architecture
// rule: pure core, thin edges".

// MARK: - Time

/// Source of the current time, injected so core logic stays deterministic.
public protocol Clock: Sendable {
    /// The current instant.
    func now() -> Date
}

/// The real clock.
public struct SystemClock: Clock {
    /// Creates the real clock.
    public init() {}
    /// The current time, from `Date()`.
    public func now() -> Date { Date() }
}

/// A clock that always returns the same instant. For tests and previews.
public struct FixedClock: Clock {
    /// The instant `now()` always returns.
    public var date: Date
    /// - Parameter date: The instant to return.
    public init(_ date: Date) { self.date = date }
    /// Returns `date`.
    public func now() -> Date { date }
}

// MARK: - Notes typed during the meeting

/// One line of the notepad, or a Mark (⌘⇧M).
public struct NoteLine: Codable, Hashable, Sendable {
    /// What was typed. Empty for a bare Mark.
    public var text: String
    /// Seconds since the recording started when the line was begun.
    /// `nil` for notes typed before recording started.
    public var time: Double?
    /// `true` when created by the Mark command rather than typed.
    public var isMark: Bool

    /// Creates a note line. `isMark` is `false` unless the Mark command made it.
    public init(text: String, time: Double?, isMark: Bool = false) {
        self.text = text
        self.time = time
        self.isMark = isMark
    }
}

// MARK: - Calendar

/// A calendar event, reduced to what Matu needs. Read from macOS Calendar.
public struct CalendarEvent: Codable, Hashable, Sendable {
    /// The calendar's identifier for the event.
    public var id: String
    /// The event title, as the calendar has it.
    public var title: String
    /// When the event starts.
    public var start: Date
    /// When the event ends.
    public var end: Date
    /// Display names of the other attendees (not the user).
    public var attendees: [String]
    /// Conferencing link if the event has one (Zoom, Meet, Teams…).
    public var meetingURL: URL?

    /// Creates an event. `attendees` defaults to none and `meetingURL` to `nil`.
    public init(id: String, title: String, start: Date, end: Date,
                attendees: [String] = [], meetingURL: URL? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.attendees = attendees
        self.meetingURL = meetingURL
    }
}

/// Port: read events from the user's calendars.
public protocol CalendarSource: Sendable {
    /// Events overlapping `[from, to]`, in start order.
    /// - Throws: `CalendarError.accessDenied` when the user has not granted access.
    func events(from: Date, to: Date) async throws -> [CalendarEvent]
}

/// Errors from a `CalendarSource`.
public enum CalendarError: Error, Equatable, Sendable {
    /// The user has not granted Matu access to their calendars.
    case accessDenied
}

// MARK: - Summary templates and summaries

/// How a meeting type is summarised: which sections, and extra guidance.
public struct SummaryTemplate: Codable, Hashable, Sendable, Identifiable {
    /// Stable identifier, stored in `Meeting.templateID`.
    public var id: String
    /// The template's display name.
    public var name: String
    /// Section headings the summary must contain, in order.
    public var sections: [String]
    /// Extra instructions for the model (tone, focus).
    public var instructions: String
    /// Lower-cased words that, found in an event title, suggest this template.
    public var titleKeywords: [String]
    /// What this kind of meeting is and what the notes are for, written into
    /// the prompt after the type's name. Empty for a template saved before
    /// it existed.
    public var about: String
    /// What one topic is for this kind of meeting, such as "Each person's
    /// update is one topic". Empty means "each subject discussed".
    public var topicGuidance: String
    /// One line of guidance per section title: what belongs in it. A
    /// section with no entry gets no line. Keyed by the title as written in
    /// `sections`, so a renamed section loses its line rather than keeping a
    /// stale one.
    public var sectionRules: [String: String]

    /// Creates a template. Everything after `sections` defaults to empty.
    public init(id: String, name: String, sections: [String],
                instructions: String = "", titleKeywords: [String] = [],
                about: String = "", topicGuidance: String = "", sectionRules: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.sections = sections
        self.instructions = instructions
        self.titleKeywords = titleKeywords
        self.about = about
        self.topicGuidance = topicGuidance
        self.sectionRules = sectionRules
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, sections, instructions, titleKeywords, about, topicGuidance, sectionRules
    }

    /// Decodes a template; `about`, `topicGuidance` and `sectionRules` may be
    /// absent, as in templates the user saved before Matu 0.2.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id),
                  name: try c.decode(String.self, forKey: .name),
                  sections: try c.decode([String].self, forKey: .sections),
                  instructions: try c.decodeIfPresent(String.self, forKey: .instructions) ?? "",
                  titleKeywords: try c.decodeIfPresent([String].self, forKey: .titleKeywords) ?? [],
                  about: try c.decodeIfPresent(String.self, forKey: .about) ?? "",
                  topicGuidance: try c.decodeIfPresent(String.self, forKey: .topicGuidance) ?? "",
                  sectionRules: try c.decodeIfPresent([String: String].self, forKey: .sectionRules) ?? [:])
    }
}

/// One bullet in a summary section, optionally anchored to a transcript time.
public struct SummaryItem: Codable, Hashable, Sendable {
    /// The bullet's text.
    public var text: String
    /// Seconds since the start of the meeting; `nil` when not tied to a moment.
    public var time: Double?
    /// For action items: who owns it, if stated.
    public var owner: String?
    /// The persona `owner` names, when the meeting's speakers were tagged and
    /// the name matched a participant. Omitted from
    /// `summary.json` when `nil`, so older files are unchanged.
    public var ownerPersonaID: String?

    /// Creates an item. Only `text` is required.
    public init(text: String, time: Double? = nil, owner: String? = nil, ownerPersonaID: String? = nil) {
        self.text = text
        self.time = time
        self.owner = owner
        self.ownerPersonaID = ownerPersonaID
    }
}

/// One section of a summary: a heading and its bullets.
public struct SummarySection: Codable, Hashable, Sendable {
    /// The section heading.
    public var title: String
    /// The section's bullets, in order.
    public var items: [SummaryItem]

    /// Creates a section.
    public init(title: String, items: [SummaryItem]) {
        self.title = title
        self.items = items
    }
}

/// One point of a topic: a full sentence with an optional bold lead-in.
public struct SummaryPoint: Codable, Hashable, Sendable {
    /// A lead-in of one to three words, such as "Deadline"; `nil` when none.
    public var label: String?
    /// The point, as one sentence.
    public var text: String
    /// Seconds since the start of the meeting; `nil` when not tied to a moment.
    public var time: Double?

    /// Creates a point. Only `text` is required.
    public init(label: String? = nil, text: String, time: Double? = nil) {
        self.label = label
        self.text = text
        self.time = time
    }
}

/// One subject of the meeting: where it started, what was said, and its points.
public struct SummaryTopic: Codable, Hashable, Sendable {
    /// The subject, named specifically.
    public var title: String
    /// Seconds since the start of the meeting where the subject began.
    public var time: Double?
    /// What was discussed and where it ended up, as prose.
    public var summary: String
    /// The specific points, in order.
    public var points: [SummaryPoint]

    /// Creates a topic.
    public init(title: String, time: Double? = nil, summary: String, points: [SummaryPoint] = []) {
        self.title = title
        self.time = time
        self.summary = summary
        self.points = points
    }
}

/// Someone who spoke or was named as attending, with who they are as the
/// meeting described them.
public struct SummaryPerson: Codable, Hashable, Sendable {
    /// The name as used in the meeting.
    public var name: String
    /// Role, organization or background as stated; empty when nothing was said.
    public var role: String

    /// Creates a person.
    public init(name: String, role: String = "") {
        self.name = name
        self.role = role
    }
}

/// A note the user typed, expanded with what was actually said around it.
public struct FilledNote: Codable, Hashable, Sendable {
    /// The note as the user typed it.
    public var note: NoteLine
    /// The model's expansion, grounded in the transcript near `note.time`.
    public var detail: String

    /// Creates a filled note.
    public init(note: NoteLine, detail: String) {
        self.note = note
        self.detail = detail
    }
}

/// The structured result of summarising one meeting. Stored as `summary.json`
/// and rendered to `summary.md`.
public struct Summary: Codable, Hashable, Sendable {
    /// The `SummaryTemplate.id` the summary was written with.
    public var templateID: String
    /// A title naming the meeting's main subjects; empty when none was given.
    /// Used only for a meeting that still has its placeholder title.
    public var title: String
    /// The opening line of the notes: who met, why, and the outcome.
    public var overview: String
    /// Who took part, with their roles as stated.
    public var people: [SummaryPerson]
    /// The subjects discussed, in the order they came up.
    public var topics: [SummaryTopic]
    /// The summary's sections, in order.
    public var sections: [SummarySection]
    /// The user's notes, each expanded from the transcript.
    public var filledNotes: [FilledNote]
    /// Model that produced it, for provenance.
    public var model: String

    /// Creates a summary. `title`, `people` and `topics` default to empty.
    public init(templateID: String, title: String = "", overview: String, people: [SummaryPerson] = [],
                topics: [SummaryTopic] = [], sections: [SummarySection],
                filledNotes: [FilledNote], model: String) {
        self.templateID = templateID
        self.title = title
        self.overview = overview
        self.people = people
        self.topics = topics
        self.sections = sections
        self.filledNotes = filledNotes
        self.model = model
    }

    private enum CodingKeys: String, CodingKey {
        case templateID, title, overview, people, topics, sections, filledNotes, model
    }

    /// Decodes a summary; `title`, `people` and `topics` may be absent, as in
    /// every `summary.json` written before Matu 0.2.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(templateID: try c.decode(String.self, forKey: .templateID),
                  title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
                  overview: try c.decode(String.self, forKey: .overview),
                  people: try c.decodeIfPresent([SummaryPerson].self, forKey: .people) ?? [],
                  topics: try c.decodeIfPresent([SummaryTopic].self, forKey: .topics) ?? [],
                  sections: try c.decode([SummarySection].self, forKey: .sections),
                  filledNotes: try c.decode([FilledNote].self, forKey: .filledNotes),
                  model: try c.decode(String.self, forKey: .model))
    }
}

// MARK: - Chat model (local LLM server)

/// One message of a chat request, in the OpenAI chat format.
public struct ChatMessage: Codable, Hashable, Sendable {
    /// Who a message is from.
    public enum Role: String, Codable, Sendable { case system, user, assistant }
    /// Who the message is from.
    public var role: Role
    /// The message text.
    public var content: String

    /// Creates a message.
    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

/// One chat completion request to the model server.
public struct ChatRequest: Hashable, Sendable {
    /// The model ID as the server lists it. Never replaced by another model.
    public var model: String
    /// The conversation, in order.
    public var messages: [ChatMessage]
    /// Sampling temperature; 0 by default.
    public var temperature: Double
    /// Sampling seed; 42 by default. Left out of the request when `nil`.
    public var seed: Int?
    /// The most tokens the answer may use. Left out of the request when `nil`.
    public var maxTokens: Int?

    /// Creates a request: temperature 0, seed 42 and no token limit unless given.
    public init(model: String, messages: [ChatMessage], temperature: Double = 0,
                seed: Int? = 42, maxTokens: Int? = nil) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.seed = seed
        self.maxTokens = maxTokens
    }
}

/// Port: a local OpenAI-compatible chat server (LM Studio, Ollama, mlx_lm.server).
public protocol ChatModel: Sendable {
    /// Model IDs the server reports at `/v1/models`.
    func listModels() async throws -> [String]
    /// Runs one chat completion and returns the assistant text, with any
    /// `<think>…</think>` reasoning removed.
    func complete(_ request: ChatRequest) async throws -> String
}

/// Errors from a `ChatModel` or a `ModelContextPreparing`.
public enum ChatModelError: Error, Equatable, Sendable {
    /// Nothing answered at the server address.
    case serverUnreachable(URL)
    /// The server at the address took longer than `seconds` to answer. For
    /// a local server this usually means it accepted the request and is
    /// still generating, not that it is offline.
    case timedOut(URL, seconds: TimeInterval)
    /// The server stopped the answer at its token limit (`finish_reason`
    /// `length`): `maxTokens` when the request set one, else the server's
    /// own limit. The text is incomplete, so it is never returned. A model
    /// stuck repeating itself ends this way.
    case answerCutOff(maxTokens: Int?)
    /// The requested model is not served. Never substitute another model.
    case modelNotFound(requested: String, available: [String])
    /// Non-2xx response.
    case http(status: Int, body: String)
    /// A 2xx response that could not be decoded.
    case badResponse(String)
    /// The request was longer than the context the server loaded the model
    /// with. `serverContext` is that context when the error names it (LM
    /// Studio says `n_ctx: 4096`), else `nil`.
    case contextExceeded(serverContext: Int?)
    /// The server would not load `model` with `contextTokens` of context, for
    /// `reason` (the server's own words where it gave any).
    case loadFailed(model: String, contextTokens: Int, reason: String)
}

/// Port: makes sure a model is loaded with enough context before Matu
/// sends it a long request. LM Studio's (`LMStudioModelLoader`)
/// loads the model with the context asked for. Ollama's
/// (`OllamaModelLoader`) cannot set a context, so it reads the one
/// the Ollama model was made with. Other servers have none.
public protocol ModelContextPreparing: Sendable {
    /// Loads `model` if it is not loaded already, with `contextTokens` of
    /// context where the server lets Matu choose, and returns the context
    /// the server will use: `contextTokens`, or less when the model or the
    /// server cannot go that high.
    func prepare(model: String, contextTokens: Int) async throws -> Int

    /// Ends one use of `model` that a successful `prepare` began. When no use
    /// is left, a model this preparer loaded is unloaded after `idle` (`.zero`:
    /// before returning), so its memory is free for other work. A model that
    /// was already loaded when Matu came to it is left loaded. Never
    /// throws: a failed unload must not fail the summary or answer it follows;
    /// the next release tries again.
    func release(model: String, after idle: Duration) async
}

/// Port: how much memory loading a model would take, so a summary can wait
/// until it fits rather than push the user's apps into swap.
public protocol ModelMemoryEstimating: Sendable {
    /// Bytes loading `model` would add now: 0 when it is already loaded,
    /// `nil` when the server cannot say. `nil` never holds a summary back.
    func memoryNeeded(model: String) async -> UInt64?
}

// MARK: - Speech-to-text

/// Port: on-device transcription of one audio file.
public protocol SpeechTranscribing: Sendable {
    /// Transcribes `file`, labelling every segment with `speaker`.
    /// Segment times are seconds from the start of the file.
    /// - Parameters:
    ///   - file: One recorded track.
    ///   - speaker: The label for every segment.
    ///   - locale: The meeting's language.
    ///   - splitAt: Times, in seconds, where the voice model heard the
    ///     speaker change; no segment spans one when word timings allow.
    /// - Throws: `TranscriptionError`.
    func transcribe(file: URL, speaker: Speaker, locale: Locale, splitAt: [Double]) async throws
        -> [TranscriptSegment]
}

extension SpeechTranscribing {
    /// Transcribes `file` with no known speaker changes.
    public func transcribe(file: URL, speaker: Speaker, locale: Locale) async throws -> [TranscriptSegment] {
        try await transcribe(file: file, speaker: speaker, locale: locale, splitAt: [])
    }
}

/// Errors from a `SpeechTranscribing`.
public enum TranscriptionError: Error, Equatable, Sendable {
    /// The speech model for this language is not on the Mac. Offer the download;
    /// never fall back to another language.
    case modelNotInstalled(localeIdentifier: String)
    /// The transcriber does not support this language.
    case unsupportedLocale(localeIdentifier: String)
    /// The audio file could not be read, for the reason given.
    case unreadableAudio(String)
}

// MARK: - Audio capture

/// A macOS permission that recording needs.
public enum CapturePermission: String, Codable, Sendable {
    /// Microphone access.
    case microphone
    /// "Screen & System Audio Recording", needed for call audio.
    case systemAudio
}

/// Files produced by one recording.
public struct RecordingResult: Hashable, Sendable {
    /// The microphone recording.
    public var micFile: URL
    /// `nil` for in-person recordings.
    public var systemFile: URL?
    /// Recorded time, excluding pauses, in seconds.
    public var duration: Double

    /// Creates a result.
    public init(micFile: URL, systemFile: URL?, duration: Double) {
        self.micFile = micFile
        self.systemFile = systemFile
        self.duration = duration
    }
}

/// Input levels for the recorder's level lines, 0…1.
public struct AudioLevels: Hashable, Sendable {
    /// Microphone level, 0…1.
    public var mic: Float
    /// System audio level, 0…1; `nil` when system audio is not being recorded.
    public var system: Float?

    /// Creates a pair of levels.
    public init(mic: Float, system: Float?) {
        self.mic = mic
        self.system = system
    }
}

/// Port: records the microphone and, in call mode, the call's system audio,
/// to separate files in `folder`.
public protocol AudioCapturing: AnyObject, Sendable {
    /// - Throws: `CaptureError.permissionDenied` before writing anything if a
    ///   needed permission is missing. Call mode never silently records mic only.
    func start(mode: CaptureMode, folder: URL) async throws
    /// Pauses the recording. Paused time is not counted in `elapsed`.
    func pause() async
    /// Continues a paused recording.
    func resume() async throws
    /// Stops the recording and returns its files.
    func stop() async throws -> RecordingResult
    /// Seconds recorded so far, excluding pauses.
    var elapsed: Double { get async }
    /// The current input levels.
    var levels: AudioLevels { get async }
}

/// Errors from an `AudioCapturing`.
public enum CaptureError: Error, Equatable, Sendable {
    /// A permission recording needs is missing; nothing was written.
    case permissionDenied(CapturePermission)
    /// `start` was called while already recording.
    case alreadyRecording
    /// There is no recording to pause, resume or stop.
    case notRecording
    /// Writing audio to disk failed; recording has stopped.
    case writeFailed(String)
}

// MARK: - Model server settings

/// Known local servers. All speak the OpenAI-compatible API.
public enum ModelServerPreset: String, Codable, Sendable, CaseIterable {
    /// LM Studio (answers only while its app is open), Ollama (a background
    /// service and the default), `mlx_lm.server`, or any other address.
    case lmStudio, ollama, mlx, custom

    /// The server's display name.
    public var label: String {
        switch self {
        case .lmStudio: return "LM Studio"
        case .ollama: return "Ollama"
        case .mlx: return "MLX (mlx_lm.server)"
        case .custom: return "Custom"
        }
    }

    /// Default base URL, ending in `/v1`. `nil` for `.custom`.
    public var defaultBaseURL: URL? {
        switch self {
        case .lmStudio: return URL(string: "http://localhost:1234/v1")
        case .ollama: return URL(string: "http://localhost:11434/v1")
        case .mlx: return URL(string: "http://localhost:8080/v1")
        case .custom: return nil
        }
    }

    /// The `reasoning_effort` Matu sends this server, or `nil` for none.
    ///
    /// Ollama gets `"none"`, which turns a reasoning model's thinking off.
    /// Gemma 4 26B, the default model, otherwise thought for over 6,000
    /// tokens on a 23-minute meeting, re-checking its draft without ever
    /// answering. With thinking off the same prompt gave a complete summary
    /// in 459 tokens and 36 s (2026-12-03). The other servers get nothing:
    /// whether they accept the option was not checked.
    public var reasoningEffort: String? {
        self == .ollama ? "none" : nil
    }
}
