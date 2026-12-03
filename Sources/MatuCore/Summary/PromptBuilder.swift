import Foundation

/// Builds the chat messages sent to the model when summarising.
///
/// Three prompts exist. A transcript that fits the context gets one
/// *single-call* prompt that asks for the final JSON. A longer one is split by
/// `TranscriptChunker`: each chunk gets a *map* prompt asking for timed
/// plain-text notes, and one *reduce* prompt turns those notes into the final
/// JSON. All prompts are pure functions of their inputs, so the same meeting
/// always produces byte-identical requests.
///
/// The JSON the model must answer with is:
///
/// ```json
/// {"overview": "…",
///  "sections": [{"title": "…", "items": [{"text": "…", "time": "mm:ss" | null, "owner": "…" | null}]}],
///  "filled_notes": [{"index": 0, "detail": "…"}]}
/// ```
public enum PromptBuilder {
    /// The JSON shape, as written into the prompts.
    static let jsonShape = #"{"overview": string, "sections": [{"title": string, "items": [{"text": string, "time": "mm:ss" or null, "owner": string or null}]}], "filled_notes": [{"index": integer, "detail": string}]}"#

    /// One transcript line as shown to the model.
    ///
    /// - Parameter segment: A transcript segment.
    /// - Returns: `[mm:ss] Speaker: text`, or `[h:mm:ss] …` from an hour on.
    public static func transcriptLine(_ segment: TranscriptSegment) -> String {
        "[\(SummaryTimestamp.format(segment.start))] \(segment.speaker.label): \(segment.text)"
    }

    /// The user's notes as a numbered list; the number is the index the model
    /// uses in `filled_notes`.
    ///
    /// - Parameter notes: Notes in notepad order.
    /// - Returns: One line per note, `i. [mm:ss] text`. A Mark is shown as
    ///   `◆`; a note typed before recording started shows `[before recording]`.
    ///   `(none)` when there are no notes.
    public static func notesBlock(_ notes: [NoteLine]) -> String {
        guard !notes.isEmpty else { return "(none)" }
        return notes.enumerated().map { i, note in
            let time = note.time.map { "[\(SummaryTimestamp.format($0))]" } ?? "[before recording]"
            let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let body: String
            if note.isMark {
                body = text.isEmpty ? "◆ (marked moment, no text)" : "◆ \(text)"
            } else {
                body = text
            }
            return "\(i). \(time) \(body)"
        }.joined(separator: "\n")
    }

    /// The prompt for a transcript that fits in one request.
    ///
    /// - Parameters:
    ///   - template: Sets the required section titles and extra guidance.
    ///   - notes: The user's notes, to be expanded in `filled_notes`.
    ///   - segments: The whole transcript, in time order.
    ///   - duration: Meeting length in seconds; item times must lie inside it.
    /// - Returns: A system message (rules and JSON shape) and a user message
    ///   (notes and transcript).
    public static func summaryMessages(template: SummaryTemplate, notes: [NoteLine],
                                       segments: [TranscriptSegment], duration: Double) -> [ChatMessage] {
        summaryMessages(template: template, notes: notes, segments: segments, duration: duration, speakers: nil)
    }

    /// ``summaryMessages(template:notes:segments:duration:)`` with the
    /// meeting's tagged speakers: a participants list before the
    /// transcript, persona names on the lines, and an owner rule that uses
    /// those names. `speakers: nil` gives exactly the untagged prompt.
    /// - Parameters:
    ///   - template: The summary template.
    ///   - notes: The user's notes.
    ///   - segments: The non-blank segments.
    ///   - duration: Meeting length in seconds.
    ///   - speakers: Names for `segments` (same count and order) and the participants.
    /// - Returns: The system and user messages.
    public static func summaryMessages(template: SummaryTemplate, notes: [NoteLine], segments: [TranscriptSegment],
                                       duration: Double, speakers: PromptSpeakers?) -> [ChatMessage] {
        let system = jsonSystemPrompt(template: template, duration: duration, source: .transcript, speakers: speakers)
        let user = """
            Meeting length: \(SummaryTimestamp.format(duration))

            User notes (index, time, text):
            \(notesBlock(notes))

            \(participantsSection(speakers))Transcript:
            \(lines(segments, speakers?.names).joined(separator: "\n"))
            """
        return [ChatMessage(role: .system, content: system), ChatMessage(role: .user, content: user)]
    }

    /// The map prompt for one chunk of a long transcript.
    ///
    /// - Parameters:
    ///   - template: Its section titles tell the model what to look for.
    ///   - notes: All of the user's notes; the model expands those whose time
    ///     falls in this part.
    ///   - chunk: The segments of this part (non-empty).
    ///   - part: 1-based number of this part.
    ///   - count: Total number of parts.
    /// - Returns: A system and a user message asking for plain-text notes.
    public static func mapMessages(template: SummaryTemplate, notes: [NoteLine],
                                   chunk: [TranscriptSegment], part: Int, of count: Int) -> [ChatMessage] {
        mapMessages(template: template, notes: notes, chunk: chunk, names: nil, part: part, of: count, speakers: nil)
    }

    /// ``mapMessages(template:notes:chunk:part:of:)`` with tagged speakers.
    /// - Parameters:
    ///   - template: The summary template.
    ///   - notes: The user's notes.
    ///   - chunk: This part's segments.
    ///   - names: One name per segment of `chunk`; `nil` uses track labels.
    ///   - part: 1-based part number.
    ///   - count: Number of parts.
    ///   - speakers: The participants; `nil` gives the untagged prompt.
    /// - Returns: The system and user messages.
    public static func mapMessages(template: SummaryTemplate, notes: [NoteLine], chunk: [TranscriptSegment],
                                   names: [String]?, part: Int, of count: Int,
                                   speakers: PromptSpeakers?) -> [ChatMessage] {
        let from = chunk.first.map { SummaryTimestamp.format($0.start) } ?? "00:00"
        let to = chunk.last.map { SummaryTimestamp.format($0.start) } ?? "00:00"
        let system = """
            You are taking notes on part \(part) of \(count) of a meeting transcript for Matu. \
            The notes from every part are combined later into one summary with these sections: \
            \(quotedList(template.sections)).

            Rules:
            - Write plain-text notes, one per line, each starting with "- " and the [mm:ss] time of the transcript line it comes from, copied exactly.
            - Cover decisions, action items (with who owns each, if said), open questions, and anything else that belongs in the sections above.
            - If a user note's time falls inside this part, add a line "- NOTE <index>: " followed by what was said around that time.
            - Write only what this part of the transcript supports. Do not guess. Do not write JSON.

            Meeting type: \(template.name). \(template.instructions)
            """
        let user = """
            User notes (index, time, text):
            \(notesBlock(notes))

            \(participantsSection(speakers))Transcript part \(part) of \(count), from [\(from)] to [\(to)]:
            \(lines(chunk, names).joined(separator: "\n"))
            """
        return [ChatMessage(role: .system, content: system), ChatMessage(role: .user, content: user)]
    }

    /// The reduce prompt: turns the per-part notes into the final JSON.
    ///
    /// - Parameters:
    ///   - template: Sets the required section titles and extra guidance.
    ///   - notes: The user's notes, to be expanded in `filled_notes`.
    ///   - partials: The map answers, in part order.
    ///   - duration: Meeting length in seconds; item times must lie inside it.
    /// - Returns: A system message (rules and JSON shape) and a user message
    ///   (user notes and every part's notes).
    public static func reduceMessages(template: SummaryTemplate, notes: [NoteLine],
                                      partials: [String], duration: Double) -> [ChatMessage] {
        reduceMessages(template: template, notes: notes, partials: partials, duration: duration, speakers: nil)
    }

    /// ``reduceMessages(template:notes:partials:duration:)`` with tagged speakers.
    /// - Parameters:
    ///   - template: The summary template.
    ///   - notes: The user's notes.
    ///   - partials: The map step's notes, in order.
    ///   - duration: Meeting length in seconds.
    ///   - speakers: The participants; `nil` gives the untagged prompt.
    /// - Returns: The system and user messages.
    public static func reduceMessages(template: SummaryTemplate, notes: [NoteLine], partials: [String],
                                      duration: Double, speakers: PromptSpeakers?) -> [ChatMessage] {
        let system = jsonSystemPrompt(template: template, duration: duration, source: .partNotes, speakers: speakers)
        let parts = partials.enumerated().map { i, text in
            "Notes on part \(i + 1) of \(partials.count):\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))"
        }.joined(separator: "\n\n")
        let user = """
            Meeting length: \(SummaryTimestamp.format(duration))

            User notes (index, time, text):
            \(notesBlock(notes))

            \(participantsSection(speakers))\(parts)
            """
        return [ChatMessage(role: .system, content: system), ChatMessage(role: .user, content: user)]
    }

    /// The follow-up sent after an answer failed validation.
    ///
    /// - Parameter error: What was wrong with the previous answer.
    /// - Returns: A user message naming the problem and asking for the JSON again.
    public static func correctionMessage(for error: SummaryError) -> ChatMessage {
        ChatMessage(role: .user, content: """
            Your previous answer could not be used: \(error.description)
            Answer again with ONLY the corrected JSON object, in the shape and with the section titles given above. \
            No prose and no code fences.
            """)
    }

    // MARK: - Private

    enum Source { case transcript, partNotes }

    static func quotedList(_ items: [String]) -> String {
        items.map { "\"\($0)\"" }.joined(separator: ", ")
    }

    /// One transcript line with a given speaker name.
    /// - Parameters:
    ///   - segment: The segment.
    ///   - name: The speaker's name.
    /// - Returns: `[mm:ss] Name: text`.
    public static func transcriptLine(_ segment: TranscriptSegment, name: String) -> String {
        "[\(SummaryTimestamp.format(segment.start))] \(name): \(segment.text)"
    }

    static func lines(_ segments: [TranscriptSegment], _ names: [String]?) -> [String] {
        guard let names else { return segments.map(transcriptLine) }
        return segments.enumerated().map { i, s in
            i < names.count ? transcriptLine(s, name: names[i]) : transcriptLine(s)
        }
    }

    static func participantsSection(_ speakers: PromptSpeakers?) -> String {
        guard let speakers else { return "" }
        return "Participants:\n\(speakers.participantsBlock)\n\n"
    }

    static func ownerRule(_ speakers: PromptSpeakers?) -> String {
        guard let speakers else {
            return #""owner": for action items, the person responsible, if it was said; otherwise null. "Me" is the user."#
        }
        return #""owner": for action items, the person responsible, if it was said, written exactly as they appear under Participants; otherwise null. ""#
            + speakers.meName + #"" is the user."#
    }

    static func jsonSystemPrompt(template: SummaryTemplate, duration: Double, source: Source,
                                 speakers: PromptSpeakers? = nil) -> String {
        let input: String
        let timeSource: String
        switch source {
        case .transcript:
            input = "You will be given the user's notes and the transcript of one meeting."
            timeSource = "the transcript line the item comes from, copied from its [mm:ss] or [h:mm:ss] prefix"
        case .partNotes:
            input = "You will be given the user's notes and notes taken on consecutive parts of one meeting, in order. "
                + "Parts overlap slightly, so the same point may appear twice; report it once."
            timeSource = "the note the item comes from, copied from its [mm:ss] or [h:mm:ss] prefix"
        }
        return """
            You summarise meetings for Matu. \(input)

            Answer with ONLY one JSON object: no text before or after it, and no code fences. Its shape is:
            \(jsonShape)

            Rules:
            - "overview": two to four sentences on what the meeting was about and what came of it.
            - "sections": exactly these titles, in this order, each once: \(quotedList(template.sections)). \
            A section with nothing to report has "items": [].
            - "time": the time of \(timeSource), in the same format. \
            Use null when an item is not tied to one moment. Never invent a time. \
            Every time must be between 00:00 and \(SummaryTimestamp.format(duration)).
            - \(ownerRule(speakers))
            - "filled_notes": one entry per user note, with the note's index. "detail" expands the note with what \
            was actually said around the note's time, in one to three sentences.
            - Write only what the meeting supports. Do not guess or add outside knowledge.

            Meeting type: \(template.name). \(template.instructions)
            """
    }
}
