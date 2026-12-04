import Foundation

/// Summarises one meeting with a local chat model, map-reduce style.
///
/// 1. Blank segments are left out; if nothing is left, `SummaryError.noSpeech`
///    is thrown and the model is never called.
/// 2. Planning uses five sixths of the context (`usableContext`), because the
///    token estimate (`TranscriptChunker`) runs short of the model's real
///    count. The transcript budget is that usable context minus a quarter
///    reserved for the answer, minus the larger of the single-call and
///    per-part prompts' own estimated sizes.
/// 3. If the transcript fits, one call asks for the final JSON. Otherwise each
///    chunk gets a map call returning plain-text notes, and one reduce call
///    turns them into the final JSON.
/// 4. The final answer goes through `SummaryParser`. If it fails, the call is
///    repeated once with the bad answer and a correction appended; a second
///    failure throws `SummaryError.invalidOutput(raw:)`.
///
/// 5. If the server answers that a request is longer than the context it has
///    loaded (`ChatModelError.contextExceeded`), the meeting is planned again,
///    once, for the context the server names, or for half the context when it
///    names none smaller. A second overflow propagates.
///
/// Every request uses temperature 0 and `Summarizer.seed`. Other
/// `ChatModelError`s propagate unchanged.
public struct Summarizer: Sendable {
    /// The seed sent with every request, so reruns are as repeatable as the
    /// server allows.
    public static let seed = 42
    /// Segments repeated between neighbouring chunks.
    public static let overlapSegments = 2
    /// The smallest transcript budget, in estimated tokens, worth sending.
    /// Below this the context cannot usefully hold any transcript.
    static let minimumTranscriptBudget = 64

    private let chat: any ChatModel
    private let model: String

    /// - Parameters:
    ///   - chat: The chat server port.
    ///   - model: The model ID to request; it is never substituted.
    public init(chat: any ChatModel, model: String) {
        self.chat = chat
        self.model = model
    }

    /// The part of `contextTokens` Matu plans with: five sixths.
    ///
    /// Matu estimates tokens as characters / 4, and real tokenisers count
    /// more for transcripts. On 2026-12-01, a request Matu estimated at
    /// 5,825 tokens was 6,314 tokens to Gemma 4 in LM Studio (8.4% more), and
    /// an 11,000-character transcript part was 2,993 tokens against 2,750
    /// estimated (8.8% more). Planning with 5/6 of the context leaves 20%
    /// for that difference.
    public static func usableContext(_ contextTokens: Int) -> Int { contextTokens * 5 / 6 }

    /// Estimated tokens available for transcript lines in one request.
    ///
    /// - Returns: `usable − usable/4 − overhead`, where `usable` is
    ///   `usableContext(contextTokens)` and the overhead is the larger of the
    ///   single-call and per-part prompts built with no transcript.
    static func transcriptBudget(contextTokens: Int, template: SummaryTemplate,
                                 notes: [NoteLine], duration: Double) -> Int {
        budget(contextTokens: contextTokens, template: template, notes: notes, duration: duration,
               speakers: nil, tagged: false)
    }

    static func budget(contextTokens: Int, template: SummaryTemplate, notes: [NoteLine], duration: Double,
                       speakers: PromptSpeakers?, tagged: Bool) -> Int {
        let usable = usableContext(contextTokens)
        let single = promptTokens(PromptBuilder.summaryMessages(template: template, notes: notes, segments: [],
                                                                duration: duration, speakers: speakers))
        // Part numbers are written into the per-part prompt; 999 of 999 is the widest they get in practice.
        let part = promptTokens(PromptBuilder.mapMessages(template: template, notes: notes, chunk: [],
                                                          names: tagged ? [] : nil, part: 999, of: 999,
                                                          speakers: speakers))
        return usable - responseReserve(usable) - max(single, part)
    }

    static func responseReserve(_ contextTokens: Int) -> Int { contextTokens / 4 }

    static func promptTokens(_ messages: [ChatMessage]) -> Int {
        messages.map { TranscriptChunker.estimatedTokens(text: $0.content) }.reduce(0, +)
    }

    /// Produces a validated summary of one meeting.
    ///
    /// - Parameters:
    ///   - segments: The merged transcript, in time order.
    ///   - notes: The user's notes and Marks, in notepad order.
    ///   - template: Sets the required sections.
    ///   - duration: Meeting length in seconds; item times must lie inside it.
    ///   - contextTokens: The model's context window, in tokens.
    /// - Returns: The summary, with `model` recorded for provenance.
    /// - Throws: `SummaryError.noSpeech` for a transcript with no words;
    ///   `SummaryError.contextTooSmall` when the prompt (or the combined map
    ///   notes) cannot fit; `SummaryError.invalidOutput(raw:)` after two
    ///   invalid answers; any `ChatModelError` from the server, unchanged.
    public func summarize(segments: [TranscriptSegment], notes: [NoteLine], template: SummaryTemplate,
                          duration: Double, contextTokens: Int = 8000) async throws -> Summary {
        try await summarize(segments: segments, notes: notes, template: template, duration: duration,
                            contextTokens: contextTokens, attribution: nil)
    }

    /// ``summarize(segments:notes:template:duration:contextTokens:)`` for a
    /// meeting whose speakers were tagged with personas. The prompt
    /// lists the participants and names every line; action-item owners that
    /// match a participant get ``SummaryItem/ownerPersonaID``.
    ///
    /// A `nil` or trivial attribution (nothing tagged, user still "Me")
    /// sends exactly the untagged prompt and leaves owners unresolved.
    /// - Parameters:
    ///   - segments: The transcript.
    ///   - notes: The user's notes.
    ///   - template: The summary template.
    ///   - duration: Meeting length in seconds.
    ///   - contextTokens: The model's context window.
    ///   - attribution: Who said each line of `segments`.
    /// - Returns: The summary.
    /// - Throws: As the untagged version.
    public func summarize(segments: [TranscriptSegment], notes: [NoteLine], template: SummaryTemplate,
                          duration: Double, contextTokens: Int = 8000,
                          attribution: SpeakerAttribution?) async throws -> Summary {
        do {
            return try await plan(segments: segments, notes: notes, template: template, duration: duration,
                                  contextTokens: contextTokens, attribution: attribution)
        } catch ChatModelError.contextExceeded(let serverContext) {
            let smaller = serverContext.flatMap { $0 < contextTokens ? $0 : nil } ?? contextTokens / 2
            return try await plan(segments: segments, notes: notes, template: template, duration: duration,
                                  contextTokens: smaller, attribution: attribution)
        }
    }

    private func plan(segments: [TranscriptSegment], notes: [NoteLine], template: SummaryTemplate,
                      duration: Double, contextTokens: Int,
                      attribution: SpeakerAttribution?) async throws -> Summary {
        let speakers = attribution.flatMap(PromptSpeakers.init)
        let kept = segments.indices.filter { !segments[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let speech = kept.map { segments[$0] }
        let names: [String]? = speakers.map { s in kept.map { s.names.indices.contains($0) ? s.names[$0] : segments[$0].speaker.label } }
        let spoken = speakers.map { s in PromptSpeakers(participants: s.participants, names: names ?? [], meName: s.meName) }
        guard !speech.isEmpty else { throw SummaryError.noSpeech }

        let usable = Self.usableContext(contextTokens)
        let reserve = Self.responseReserve(usable)
        let budget = Self.budget(contextTokens: contextTokens, template: template, notes: notes,
                                 duration: duration, speakers: spoken, tagged: names != nil)
        guard budget >= Self.minimumTranscriptBudget else {
            throw SummaryError.contextTooSmall(contextTokens: contextTokens,
                                               needed: Self.realTokens(usable - budget + Self.minimumTranscriptBudget))
        }

        let costs = speech.indices.map { i in
            names.map { TranscriptChunker.estimatedTokens(text: PromptBuilder.transcriptLine(speech[i], name: $0[i])) }
                ?? TranscriptChunker.estimatedTokens(speech[i])
        }
        let chunks = TranscriptChunker.chunkRanges(costs: costs, maxTokens: budget, overlapSegments: Self.overlapSegments)
        let messages: [ChatMessage]
        if chunks.count == 1 {
            messages = PromptBuilder.summaryMessages(template: template, notes: notes,
                                                     segments: speech, duration: duration, speakers: spoken)
        } else {
            var partials: [String] = []
            for (i, range) in chunks.enumerated() {
                let map = PromptBuilder.mapMessages(template: template, notes: notes, chunk: Array(speech[range]),
                                                    names: names.map { Array($0[range]) },
                                                    part: i + 1, of: chunks.count, speakers: spoken)
                let answer = try await chat.complete(request(map, maxTokens: reserve))
                partials.append(SummaryParser.stripThinking(answer).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            messages = PromptBuilder.reduceMessages(template: template, notes: notes,
                                                    partials: partials, duration: duration, speakers: spoken)
            let needed = Self.promptTokens(messages) + Self.responseReserve(usable)
            guard needed <= usable else {
                throw SummaryError.contextTooSmall(contextTokens: contextTokens, needed: Self.realTokens(needed))
            }
        }
        let summary = try await completeValidated(messages, template: template, notes: notes, duration: duration,
                                                  maxTokens: reserve)
        guard let spoken else { return summary }
        return OwnerResolver.resolve(summary, among: spoken.participants, meName: spoken.meName)
    }

    /// The context needed for `planned` tokens of usable context: the
    /// inverse of `usableContext`, rounded up.
    static func realTokens(_ planned: Int) -> Int { (planned * 6 + 4) / 5 }

    /// A request whose answer may use at most `maxTokens`: the reserve the
    /// plan kept for it. Without a cap, a model stuck repeating itself at
    /// temperature 0 generates until the context is full.
    private func request(_ messages: [ChatMessage], maxTokens: Int) -> ChatRequest {
        ChatRequest(model: model, messages: messages, temperature: 0, seed: Self.seed, maxTokens: maxTokens)
    }

    private func completeValidated(_ messages: [ChatMessage], template: SummaryTemplate,
                                   notes: [NoteLine], duration: Double, maxTokens: Int) async throws -> Summary {
        let first = try await chat.complete(request(messages, maxTokens: maxTokens))
        do {
            return try SummaryParser.parse(first, template: template, notes: notes, duration: duration, model: model)
        } catch let problem as SummaryError {
            let retry = messages + [ChatMessage(role: .assistant, content: first),
                                    PromptBuilder.correctionMessage(for: problem)]
            let second = try await chat.complete(request(retry, maxTokens: maxTokens))
            do {
                return try SummaryParser.parse(second, template: template, notes: notes, duration: duration, model: model)
            } catch is SummaryError {
                throw SummaryError.invalidOutput(raw: second)
            }
        }
    }
}
