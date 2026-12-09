import Foundation

// The "Ask this meeting" block.

/// An answer to a question about one meeting.
public struct AskAnswer: Codable, Hashable, Sendable {
    /// The answer, in plain text.
    public var text: String
    /// Transcript times (seconds) the answer rests on, for jump-to links.
    /// Every time is inside the meeting.
    public var citedTimes: [Double]

    /// - Parameters:
    ///   - text: The answer, in plain sentences.
    ///   - citedTimes: Seconds from the start of the meeting, ascending, no repeats.
    public init(text: String, citedTimes: [Double]) {
        self.text = text
        self.citedTimes = citedTimes
    }
}

/// Why a question could not be answered. `ChatModelError` from the server is
/// thrown unchanged instead.
public enum AskError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The question is empty or only whitespace. The model is not called.
    case emptyQuestion
    /// The meeting duration is negative, NaN or infinite. The model is not called.
    case invalidDuration(Double)
    /// The context window cannot hold the prompt with even a little of the
    /// transcript and room for the answer. Nothing is truncated to make it fit.
    case contextTooSmall(contextTokens: Int, needed: Int)
    /// The model's answer was not the required JSON twice (first answer, then
    /// one corrected retry). `raw` is the second answer, unchanged.
    case invalidOutput(raw: String)
    /// The stored meeting has no `transcript.json` to answer from.
    case noTranscript(id: String)

    /// A plain sentence for the user.
    public var description: String {
        switch self {
        case .emptyQuestion:
            return "Type a question first."
        case .invalidDuration(let d):
            return "The meeting's length (\(d) seconds) is not a valid duration."
        case .contextTooSmall(let have, let need):
            return "The model's context of \(have) tokens is too small to ask about this meeting; it needs about \(need)."
        case .invalidOutput:
            return "The model's answer was not in the required form, even after one correction."
        case .noTranscript(let id):
            return "Meeting \(id) has no transcript yet, so there is nothing to ask about."
        }
    }
}

/// Answers questions about one meeting from its transcript, notes and
/// summary, using the local chat model. Answers only from the meeting.
///
/// The model is asked for `{"answer": "...", "times": ["mm:ss", ...]}`.
/// Reasoning and code fences around it are removed; times outside the
/// meeting, or not in `mm:ss` / `h:mm:ss` form, are dropped. The prompt is
/// planned within five sixths of the context (`Summarizer.usableContext`),
/// since the token estimate runs short. A transcript too long for that is
/// cut down to the segments that share words with the question, and the
/// prompt says it is an excerpt. If the server still answers that the
/// request is longer than its loaded context, the question is planned and
/// asked once more for the context it names (or half, when it names none
/// smaller).
///
/// ```swift
/// let asker = MeetingAsker(chat: client, model: settings.model, contextTokens: settings.contextTokens)
/// let answer = try await asker.ask("What did we decide about PEMS-BAY?", meetingID: id, store: store)
/// print(answer.text, answer.citedTimes)   // e.g. [1250.0]
/// ```
public struct MeetingAsker: Sendable {
    /// Seed sent with every request, so a fixed server gives fixed answers.
    public static let seed = 42
    /// Tokens kept free for the answer: a quarter of the context, at least this.
    public static let minimumAnswerTokens = 256
    /// The least transcript budget worth sending, in tokens.
    static let minimumTranscriptTokens = 64

    private let chat: any ChatModel
    private let model: String
    private let contextTokens: Int

    /// - Parameters:
    ///   - chat: The local chat model server.
    ///   - model: Model id, exactly as the server lists it. Never substituted.
    ///   - contextTokens: The model's context window, in tokens.
    public init(chat: any ChatModel, model: String, contextTokens: Int = 8000) {
        self.chat = chat
        self.model = model
        self.contextTokens = contextTokens
    }

    /// Asks one question about a meeting.
    ///
    /// - Parameters:
    ///   - question: The user's question.
    ///   - transcript: The merged transcript, in time order.
    ///   - notes: The user's notes and Marks.
    ///   - summary: The meeting's summary, if there is one.
    ///   - duration: Meeting length in seconds; cited times must lie inside it.
    ///   - history: Earlier turns of this conversation, oldest first.
    /// - Returns: The answer and the transcript times it cites.
    /// - Throws: ``AskError/emptyQuestion``, ``AskError/invalidDuration(_:)``
    ///   and ``AskError/contextTooSmall(contextTokens:needed:)`` before any
    ///   model call; ``AskError/invalidOutput(raw:)`` after two malformed
    ///   answers; any `ChatModelError`, unchanged.
    public func ask(_ question: String, transcript: [TranscriptSegment], notes: [NoteLine],
                    summary: Summary?, duration: Double,
                    history: [ChatMessage] = []) async throws -> AskAnswer {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { throw AskError.emptyQuestion }
        guard duration.isFinite, duration >= 0 else { throw AskError.invalidDuration(duration) }
        do {
            return try await answer(question, transcript: transcript, notes: notes, summary: summary,
                                    duration: duration, history: history, context: contextTokens)
        } catch ChatModelError.contextExceeded(let serverContext) {
            let smaller = serverContext.flatMap { $0 < contextTokens ? $0 : nil } ?? contextTokens / 2
            return try await answer(question, transcript: transcript, notes: notes, summary: summary,
                                    duration: duration, history: history, context: smaller)
        }
    }

    private func answer(_ question: String, transcript: [TranscriptSegment], notes: [NoteLine],
                        summary: Summary?, duration: Double, history: [ChatMessage],
                        context: Int) async throws -> AskAnswer {
        var messages = try prompt(question: question, transcript: transcript, notes: notes,
                                  summary: summary, duration: duration, history: history, context: context)
        let reserve = Self.answerReserve(context)
        let first = try await chat.complete(request(messages, maxTokens: reserve))
        switch Self.parse(first, duration: duration) {
        case .success(let answer):
            return answer
        case .failure(let problem):
            messages.append(ChatMessage(role: .assistant, content: first))
            messages.append(ChatMessage(role: .user, content: Self.correction(problem.description)))
        }
        let second = try await chat.complete(request(messages, maxTokens: reserve))
        guard case .success(let answer) = Self.parse(second, duration: duration) else {
            throw AskError.invalidOutput(raw: second)
        }
        return answer
    }

    /// Asks one question about a stored meeting, reading its transcript,
    /// notes and summary from `store`.
    ///
    /// - Parameters:
    ///   - question: The user's question.
    ///   - meetingID: The meeting.
    ///   - store: Where the meeting lives.
    ///   - history: Earlier turns of this conversation, oldest first.
    /// - Returns: The answer and the transcript times it cites.
    /// - Throws: `StoreError` when the meeting cannot be read;
    ///   ``AskError/noTranscript(id:)`` when it has no transcript; otherwise
    ///   as ``ask(_:transcript:notes:summary:duration:history:)``.
    public func ask(_ question: String, meetingID: String, store: MeetingStore,
                    history: [ChatMessage] = []) async throws -> AskAnswer {
        let meeting = try store.load(id: meetingID)
        guard let transcript = try store.loadTranscript(id: meetingID) else {
            throw AskError.noTranscript(id: meetingID)
        }
        let duration = meeting.duration > 0 ? meeting.duration : (transcript.map(\.end).max() ?? 0)
        return try await ask(question, transcript: transcript, notes: try store.loadNotes(id: meetingID) ?? [],
                             summary: try store.loadSummary(id: meetingID), duration: duration, history: history)
    }

    // MARK: - Prompt

    /// Tokens kept for the answer: a quarter of the usable context, at least
    /// `minimumAnswerTokens`.
    static func answerReserve(_ context: Int) -> Int {
        max(minimumAnswerTokens, Summarizer.usableContext(context) / 4)
    }

    private func request(_ messages: [ChatMessage], maxTokens: Int) -> ChatRequest {
        ChatRequest(model: model, messages: messages, temperature: 0, seed: Self.seed, maxTokens: maxTokens)
    }

    private func prompt(question: String, transcript: [TranscriptSegment], notes: [NoteLine],
                        summary: Summary?, duration: Double, history: [ChatMessage],
                        context: Int) throws -> [ChatMessage] {
        let speech = transcript.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let lines = speech.map(PromptBuilder.transcriptLine)
        let head = Self.header(notes: notes, summary: summary, duration: duration)
        let tail = history + [ChatMessage(role: .user, content: question)]
        let tailTokens = tail.reduce(0) { $0 + TranscriptChunker.estimatedTokens(text: $1.content) + 4 }

        let whole = head + Self.completeTranscript(lines)
        let usable = Summarizer.usableContext(context)
        let available = usable - Self.answerReserve(context) - tailTokens
        if TranscriptChunker.estimatedTokens(text: whole) <= available {
            return [ChatMessage(role: .system, content: whole)] + tail
        }

        // Too long: keep the segments that share the most words with the question.
        let excerptHead = head + Self.excerptHeading(kept: 9_999_999, of: lines.count)
        let budget = available - TranscriptChunker.estimatedTokens(text: excerptHead)
        guard budget >= Self.minimumTranscriptTokens else {
            throw AskError.contextTooSmall(contextTokens: context,
                                           needed: Summarizer.realTokens(usable - budget + Self.minimumTranscriptTokens))
        }
        let keywords = Self.keywords(question)
        var scored: [(index: Int, score: Int)] = []
        for index in lines.indices {
            let score = Self.keywords(speech[index].text).intersection(keywords).count
            if score > 0 { scored.append((index, score)) }
        }
        // Highest score first; ties in time order.
        let ranked = scored.sorted { a, b in a.score != b.score ? a.score > b.score : a.index < b.index }
        var kept: [Int] = []
        var used = 0
        for candidate in ranked {
            let cost = TranscriptChunker.estimatedTokens(text: lines[candidate.index]) + 1
            if used + cost > budget { continue }
            kept.append(candidate.index)
            used += cost
        }
        kept.sort()
        let excerpt = head + Self.excerptHeading(kept: kept.count, of: lines.count)
            + (kept.isEmpty ? "(no line of the transcript shares words with the question)"
                            : kept.map { lines[$0] }.joined(separator: "\n"))
        return [ChatMessage(role: .system, content: excerpt)] + tail
    }

    private static func header(notes: [NoteLine], summary: Summary?, duration: Double) -> String {
        """
        You answer questions about one meeting. Use only this meeting's transcript, notes and summary \
        below; never outside knowledge. If they do not hold the answer, say that it was not discussed \
        in this meeting.

        Reply with only a JSON object of this shape, nothing before or after it:
        {"answer": string, "times": ["mm:ss", ...]}
        "answer" is the answer in plain sentences. "times" lists the transcript times, as shown in \
        brackets, that the answer rests on; use [] when there are none. The meeting runs from 00:00 \
        to \(SummaryTimestamp.format(duration)).

        ## Summary
        \(summaryBlock(summary))

        ## The user's notes
        \(PromptBuilder.notesBlock(notes))

        """
    }

    private static func completeTranscript(_ lines: [String]) -> String {
        "## Transcript (the complete transcript, \(lines.count) lines)\n"
            + (lines.isEmpty ? "(no speech)" : lines.joined(separator: "\n"))
    }

    private static func excerptHeading(kept: Int, of total: Int) -> String {
        "## Transcript excerpt (\(kept) of \(total) lines)\n"
            + "The transcript is too long for the model's context, so this is not the complete transcript: "
            + "it holds only the lines that share words with the question, in time order. If the excerpt, "
            + "notes and summary do not answer the question, say that this excerpt does not show it.\n"
    }

    private static func summaryBlock(_ summary: Summary?) -> String {
        guard let summary else { return "(no summary yet)" }
        var out = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        for topic in summary.topics {
            let time = topic.time.map { "[\(SummaryTimestamp.format($0))] " } ?? ""
            out += "\nTopic \(time)\(topic.title): \(topic.summary)"
            for point in topic.points {
                let pt = point.time.map { "[\(SummaryTimestamp.format($0))] " } ?? ""
                let label = point.label.map { "\($0): " } ?? ""
                out += "\n- \(pt)\(label)\(point.text)"
            }
        }
        for section in summary.sections where !section.items.isEmpty {
            out += "\n\(section.title):"
            for item in section.items {
                let time = item.time.map { "[\(SummaryTimestamp.format($0))] " } ?? ""
                let owner = item.owner.map { " (\($0))" } ?? ""
                out += "\n- \(time)\(item.text)\(owner)"
            }
        }
        for filled in summary.filledNotes {
            out += "\nNote \"\(filled.note.text)\": \(filled.detail)"
        }
        return out.isEmpty ? "(empty summary)" : out
    }

    // MARK: - Keywords

    private static let stopwords: Set<String> = [
        "a", "about", "after", "again", "all", "also", "am", "an", "and", "any", "are", "as", "at", "be",
        "been", "before", "but", "by", "can", "could", "did", "do", "does", "for", "from", "had", "has",
        "have", "he", "her", "him", "his", "how", "i", "if", "in", "into", "is", "it", "its", "just", "me",
        "my", "no", "not", "of", "on", "or", "our", "out", "she", "so", "some", "than", "that", "the",
        "their", "them", "then", "there", "they", "this", "to", "up", "us", "was", "we", "were", "what",
        "when", "where", "which", "who", "why", "will", "with", "would", "you", "your",
    ]

    /// Lower-cased words of at least two characters, without stopwords.
    static func keywords(_ text: String) -> Set<String> {
        Set(text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 2 && !stopwords.contains($0) })
    }

    // MARK: - Answer parsing

    private static func correction(_ problem: String) -> String {
        "Your reply was not usable: \(problem). Reply again with only the JSON object "
            + #"{"answer": string, "times": ["mm:ss", ...]}"# + ", with no other text."
    }

    /// Parses a model reply; `.failure` carries what was wrong, for the correction.
    static func parse(_ raw: String, duration: Double) -> Result<AskAnswer, ParseProblem> {
        let text = ReasoningStripper.strip(raw)
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else {
            return .failure(ParseProblem("it held no JSON object"))
        }
        let candidate = String(text[open...close])
        guard let object = jsonObject(candidate) ?? jsonObject(quotingBareTimes(candidate)) else {
            return .failure(ParseProblem("it held no JSON object"))
        }
        guard let answer = object["answer"] as? String else {
            return .failure(ParseProblem(#"the "answer" field is missing or not a string"#))
        }
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(ParseProblem(#"the "answer" field is empty"#)) }
        let times = (object["times"] as? [Any] ?? [])
            .compactMap { $0 as? String }
            .compactMap(TimeFormat.parse)
            .filter { $0 >= 0 && $0 <= duration }
        return .success(AskAnswer(text: trimmed, citedTimes: Array(Set(times)).sorted()))
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Quotes times a model wrote bare, outside any string: `[02:19]` and
    /// `02:19` become `"02:19"`. Small models copy the transcript's `[mm:ss]`
    /// form into "times" and repeat it after a correction (google/gemma-4-e4b,
    /// 2026-12-07). Text inside strings, such as the answer, is never changed.
    static func quotingBareTimes(_ text: String) -> String {
        let time = #"\d{1,2}:\d{2}(?::\d{2})?"#
        let bracketed = try! NSRegularExpression(pattern: #"\[\s*("# + time + #")\s*\]"#)
        let bare = try! NSRegularExpression(pattern: #"(?<![\w:"])("# + time + #")(?![\w:"])"#)
        func repair(_ part: String) -> String {
            var s = part
            s = bracketed.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "\"$1\"")
            s = bare.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "\"$1\"")
            return s
        }
        // Split into runs outside and inside string literals; repair only the outside runs.
        var result = "", outside = "", inString = false, escaped = false
        for c in text {
            if inString {
                result.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                result += repair(outside) + "\""
                outside = ""
                inString = true
            } else {
                outside.append(c)
            }
        }
        return result + repair(outside)
    }

    /// What was wrong with a model reply, worded for the correction message.
    struct ParseProblem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }
}

extension MeetingAsker.ParseProblem: Equatable {}
