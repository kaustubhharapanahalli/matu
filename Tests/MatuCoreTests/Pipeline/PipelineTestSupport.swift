import Foundation
import Testing
@testable import MatuCore

/// Fixture access for the pipeline tests. Files live in
/// `Tests/MatuCoreTests/Fixtures/pipeline/` (and the summary fixtures are
/// reused from `Fixtures/summary/`), read by path.
enum PipelineFixtures {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()      // Pipeline/
        .deletingLastPathComponent()      // MatuCoreTests/
        .appendingPathComponent("Fixtures", isDirectory: true)

    static func segments(_ name: String) throws -> [TranscriptSegment] {
        let url = fixtures.appendingPathComponent("pipeline/\(name)")
        return try JSONDecoder().decode([TranscriptSegment].self, from: Data(contentsOf: url))
    }

    /// The microphone track of the fixture call (the user, `.me`).
    static func mic() throws -> [TranscriptSegment] { try segments("mic-segments.json") }
    /// The system-audio track of the fixture call (the advisor, `.others`).
    static func system() throws -> [TranscriptSegment] { try segments("system-segments.json") }

    /// A valid one-to-one summary answer for the fixture call (reused from the
    /// summarisation block's fixtures).
    static func modelResponse() throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent("summary/model-response.txt"), encoding: .utf8)
    }

    static func notes() throws -> [NoteLine] {
        try JSONDecoder().decode([NoteLine].self,
                                 from: Data(contentsOf: fixtures.appendingPathComponent("summary/notes.json")))
    }

    static let createdAt = Date(timeIntervalSince1970: 1_796_000_000)
    static let utc = TimeZone(identifier: "UTC")!
    static let settings = PipelineSettings(model: "fixture-model", contextTokens: 8000,
                                           localeIdentifier: "en_US", defaultTemplateID: "general")

    static func meeting(id: String = "2026-11-30_140000_call", mode: CaptureMode = .call,
                        status: MeetingStatus = .recording, duration: Double = 300,
                        templateID: String? = "one-to-one", attendees: [String]? = ["Advisor"],
                        createdAt: Date = createdAt) -> Meeting {
        Meeting(id: id, title: "Advisor sync", createdAt: createdAt, duration: duration, mode: mode,
                status: status, templateID: templateID, attendees: attendees)
    }

    /// Creates the meeting in `store`, writes placeholder audio files and,
    /// unless `notes` is `false`, the fixture notes (the fixture model answer
    /// fills both). The fake transcriber never reads the audio; the pipeline
    /// only checks it exists.
    @discardableResult
    static func create(_ meeting: Meeting, in store: MeetingStore,
                       audio: [MeetingFile] = [.micAudio, .systemAudio], notes: Bool = true) throws -> Meeting {
        try store.create(meeting)
        if notes { try store.saveNotes(try Self.notes(), markdown: "notes\n", id: meeting.id) }
        for file in audio {
            try Data("fake audio".utf8).write(to: try store.url(for: file, meetingID: meeting.id))
        }
        return meeting
    }

    static func exists(_ file: MeetingFile, _ id: String, _ store: MeetingStore) throws -> Bool {
        FileManager.default.fileExists(atPath: try store.url(for: file, meetingID: id).path)
    }

    static func text(_ file: MeetingFile, _ id: String, _ store: MeetingStore) throws -> String {
        try String(contentsOf: try store.url(for: file, meetingID: id), encoding: .utf8)
    }
}

/// A fake `SpeechTranscribing` that answers per speaker from canned segments
/// or errors, records every call, and can hold calls at a gate so a test can
/// run something while a transcription is in flight.
final class PipelineFakeTranscriber: SpeechTranscribing, @unchecked Sendable {
    enum Reply {
        case segments([TranscriptSegment])
        case error(any Error)
    }

    struct Call: Equatable {
        var fileName: String
        var speaker: Speaker
        var localeIdentifier: String
    }

    private let lock = NSLock()
    private let replies: [Speaker: Reply]
    private var _calls: [Call] = []
    private var gateOpen: Bool
    private var inFlight = 0
    private var _maxInFlight = 0
    /// How long each call takes, so that overlapping calls can be seen.
    var delay: Duration = .zero

    /// - Parameters:
    ///   - replies: What to answer for each speaker. A speaker with no reply
    ///     is a test failure.
    ///   - gated: When `true`, every call waits until `openGate()`, and fails
    ///     the test after `gateTimeout` seconds.
    init(_ replies: [Speaker: Reply], gated: Bool = false) {
        self.replies = replies
        self.gateOpen = !gated
    }

    /// The call fixture: `.me` from the mic track, `.others` from the system track.
    static func callFixture(gated: Bool = false) throws -> PipelineFakeTranscriber {
        PipelineFakeTranscriber([.me: .segments(try PipelineFixtures.mic()),
                                 .others: .segments(try PipelineFixtures.system())], gated: gated)
    }

    var calls: [Call] { lock.withLock { _calls } }
    /// The speaker changes passed with the last call for each speaker.
    var splits: [Speaker: [Double]] { lock.withLock { _splits } }
    private var _splits: [Speaker: [Double]] = [:]
    /// The most calls that were running at the same moment.
    var maxInFlight: Int { lock.withLock { _maxInFlight } }

    /// How long a gated call waits for `openGate()` before failing the test.
    static let gateTimeout: TimeInterval = 10

    func openGate() {
        lock.withLock { gateOpen = true }
    }

    func transcribe(file: URL, speaker: Speaker, locale: Locale, splitAt: [Double]) async throws
        -> [TranscriptSegment] {
        let open: Bool = lock.withLock {
            _splits[speaker] = splitAt
            _calls.append(Call(fileName: file.lastPathComponent, speaker: speaker,
                               localeIdentifier: locale.identifier))
            inFlight += 1
            _maxInFlight = max(_maxInFlight, inFlight)
            return gateOpen
        }
        defer { lock.withLock { inFlight -= 1 } }
        if delay > .zero { try await Task.sleep(for: delay) }
        if !open {
            // Poll rather than park, so a call that should never have reached
            // the gate (a missing guard) fails the test instead of hanging it.
            let deadline = Date().addingTimeInterval(Self.gateTimeout)
            while !lock.withLock({ gateOpen }) {
                guard Date() < deadline else {
                    Issue.record("PipelineFakeTranscriber: gate still closed after \(Self.gateTimeout) s")
                    throw TranscriptionError.unreadableAudio("gate timeout")
                }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        switch replies[speaker] {
        case .segments(let s):
            // Label with the requested speaker, as a real transcriber does.
            return s.map { TranscriptSegment(start: $0.start, end: $0.end, speaker: speaker, text: $0.text) }
        case .error(let e):
            throw e
        case nil:
            Issue.record("PipelineFakeTranscriber has no reply for speaker \(speaker)")
            throw TranscriptionError.unreadableAudio("no fake reply")
        }
    }
}

/// A scripted `ChatModel` for the pipeline and ask tests: records every
/// request and answers from a queue. Running out of answers is a test
/// failure, never a silent empty reply.
final class PipelineFakeChat: ChatModel, @unchecked Sendable {
    enum Reply {
        case text(String)
        case error(any Error)
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var _requests: [ChatRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    var requests: [ChatRequest] { lock.withLock { _requests } }

    func listModels() async throws -> [String] { ["fixture-model"] }

    func complete(_ request: ChatRequest) async throws -> String {
        let reply: Reply? = lock.withLock {
            _requests.append(request)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        switch reply {
        case .text(let s): return s
        case .error(let e): throw e
        case nil:
            Issue.record("PipelineFakeChat ran out of replies at request \(requests.count)")
            throw ChatModelError.badResponse("no scripted reply")
        }
    }
}

/// Collects the meetings passed to `onUpdate`, in order.
final class UpdateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _meetings: [Meeting] = []

    var meetings: [Meeting] { lock.withLock { _meetings } }
    var statuses: [MeetingStatus] { meetings.map(\.status) }

    func record(_ m: Meeting) { lock.withLock { _meetings.append(m) } }
}
