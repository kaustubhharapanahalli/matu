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
/// {"title": "…", "overview": "…", "people": [{"name": "…", "role": "…"}],
///  "topics": [{"title": "…", "time": "mm:ss", "summary": "…",
///              "points": [{"label": "…", "text": "…", "time": "mm:ss" | null}]}],
///  "sections": [{"title": "…", "items": [{"text": "…", "time": "mm:ss" | null, "owner": "…" | null}]}],
///  "filled_notes": [{"index": 0, "detail": "…"}]}
/// ```
///
/// The wording of every prompt is agreed outside the code and copied here
/// word for word; the snapshot tests hold it in place.
public enum PromptBuilder {
    /// The JSON shape, as written into the prompts.
    static let jsonShape = #"{"title": string, "overview": string, "people": [{"name": string, "role": string}], "topics": [{"title": string, "time": "mm:ss", "summary": string, "points": [{"label": string, "text": string, "time": "mm:ss" or null}]}], "sections": [{"title": string, "items": [{"text": string, "time": "mm:ss" or null, "owner": string or null}]}], "filled_notes": [{"index": integer, "detail": string}]}"#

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
        let sections = quotedList(template.sections)
        let system = """
            You are taking notes on part \(part) of \(count) of a meeting transcript for Matu. \
            \(typeSentence(template)) The notes from every part are combined later into one set of meeting notes: \
            an overview, the topics discussed, and these sections: \(sections).

            The transcript comes from speech recognition, so expect misheard words. \
            Write what was meant when the context makes it clear; leave out what cannot be understood.

            Rules:
            - Write plain text, no JSON. Group your notes under a line "TOPIC: <specific title>" for each subject \
            discussed in this part, in order. \(topicGuidance(template))
            - Under each topic, write one note per line, starting with "- " and the [mm:ss] time of the transcript \
            line it comes from, copied exactly.
            - Be specific: claims, methods, numbers and results, reasons given, questions and the answers given, \
            disagreements. Each note is one full sentence and says who said it when that matters. \
            Keep numbers, names and dates exactly as said.
            - Include brief practical subjects too, such as scheduling, access and who sends what, \
            under "TOPIC: Logistics".
            - Note each person's role or background when it is stated.
            - After the topics, list anything that belongs in the sections, under a line "SECTION: <title>" \
            for each, using only these titles: \(sections). Give each action item's owner if it was said.
            - If a user note's time falls inside this part, add a line "NOTE <index>: " followed by what was \
            said around that time.
            - Write only what this part of the transcript supports. Do not guess.\(instructionsTail(template))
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

    /// "This meeting is a <name>. <about>", without a trailing space when
    /// the template has no `about` (a custom template saved before 0.2).
    static func typeSentence(_ template: SummaryTemplate) -> String {
        let about = template.about.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Meeting type: \(template.name)." + (about.isEmpty ? "" : " \(about)")
    }

    /// What one topic is; the General wording when the template gives none.
    static func topicGuidance(_ template: SummaryTemplate) -> String {
        let g = template.topicGuidance.trimmingCharacters(in: .whitespacesAndNewlines)
        return g.isEmpty ? "Each subject discussed is one topic." : g
    }

    /// The template's instructions as the prompt's last paragraph, or nothing.
    static func instructionsTail(_ template: SummaryTemplate) -> String {
        let i = template.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return i.isEmpty ? "" : "\n\n\(i)"
    }

    /// One `- "Title": rule` line per section that has a rule, in section order.
    static func sectionRuleLines(_ template: SummaryTemplate) -> String {
        template.sections.compactMap { title in
            guard let rule = template.sectionRules[title]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rule.isEmpty else { return nil }
            return "- \"\(title)\": \(rule)"
        }.map { $0 + "\n" }.joined()
    }

    static func jsonSystemPrompt(template: SummaryTemplate, duration: Double, source: Source,
                                 speakers: PromptSpeakers? = nil) -> String {
        let me = speakers?.meName ?? "Me"
        let input: String
        let timeSource: String
        switch source {
        case .transcript:
            input = "You will be given the user's own notes and the transcript of the meeting. "
                + "The transcript comes from speech recognition, so expect misheard words, missing punctuation "
                + "and names spelled several ways. Write what was meant when the context makes it clear. "
                + "Leave out what cannot be understood; never guess at it. Lines from \"\(me)\" are the user."
            timeSource = "transcript line"
        case .partNotes:
            input = "You will be given the user's own notes and notes taken on consecutive parts of one meeting, "
                + "in order. Parts overlap slightly, so the same point may appear twice; report it once. "
                + "A subject may continue from one part into the next; make it one topic."
            timeSource = "note"
        }
        return """
            You write the notes for one meeting for Matu. Write them for someone who will read your notes instead \
            of the transcript, possibly weeks later, so every sentence must make sense without the recording.

            \(input)

            \(typeSentence(template))

            Answer with ONLY one JSON object: no text before or after it, and no code fences. Its shape is:
            \(jsonShape)

            TITLE
            - "title" names the meeting by its main subject in at most eight words, such as "Budget review and \
            hiring plan". No names of people unless the meeting is about them. Matu uses it only when the meeting \
            has no calendar title.

            OVERVIEW
            - "overview" opens the notes: one or two sentences on who met, why, and the overall outcome.
            - The rest of the overview is the topics: Matu shows each topic's title with its "summary" under it, \
            in order, so the overview covers everything that was discussed. Do not repeat the topic summaries in \
            "overview".
            - Name people, projects, documents and numbers specifically.

            PEOPLE
            - "people" lists each person who spoke or was named as attending. "role" says who they are as the \
            meeting described them: role, organization or background. Use "" when nothing was said; never guess \
            a role.

            TOPICS
            - The subjects of the meeting, in the order they were first discussed. \(topicGuidance(template))
            - A subject that ran for more than a minute or two gets its own topic.
            - Brief practical subjects (scheduling, how often to meet, access, who sends what) go together in one \
            last topic titled "Logistics"; do not drop them.
            - When the conversation returns to an earlier subject, add what was said to that topic and keep its \
            first time.
            - "title" names the subject specifically, as the reader would search for it later. Never a generic \
            title such as "Discussion", "Updates" or "Technical issues".
            - "time" is where the subject starts.
            - "summary" says what was discussed on this subject and where it ended up: what was proposed, what was \
            decided and what is still open. Make it as long as the subject needs, with no sentence limit; a brief \
            subject may take one sentence.
            - "points" are three to seven specific points, or one to three for a brief subject. Use claims, \
            methods, numbers and results, reasons given, questions with the answers given, and disagreements with \
            how they were settled.
            - Each point is one full sentence that makes sense on its own. "label" is a lead-in of one to three \
            words naming what the point is about, such as "Deadline", "Reason" or "Open question". Matu shows it \
            in bold before the text.
            - Say who said it when that matters.
            - Keep numbers, names, dates and units exactly as said.

            SECTIONS
            - Exactly these titles, in this order, each once: \(quotedList(template.sections)).
            \(sectionRuleLines(template))- A section with nothing to report has "items": [].
            - Items are one short sentence each. A decision or action item may restate a topic point in brief; \
            keep the detail in the topic.
            - "owner": for action items, the person responsible, if it was said; otherwise null. "\(me)" is the \
            user. Use names exactly as they appear under Participants when there is a participants list.

            TIMES
            - Every "time" is copied from the [mm:ss] or [h:mm:ss] prefix of the \(timeSource) it comes from, \
            in the same format.
            - Use null when a point or item is not tied to one moment. Never invent a time.
            - Every time must be between 00:00 and \(SummaryTimestamp.format(duration)).

            YOUR NOTES, FILLED OUT
            - "filled_notes" has one entry per user note, with the note's index.
            - "detail" says what was actually said around the note's time, in two to four sentences.
            - If nothing in the transcript relates to the note, "detail" is "".

            FAITHFULNESS
            - Write only what the meeting supports. Add no outside knowledge and no opinions about the people.
            - Write what was said, not that something was discussed. Write "Priya proposed moving the deadline \
            to Friday because the cluster is down", not "The deadline was discussed".
            - Attribute opinions to the person who gave them. Do not present one person's view as something \
            everyone agreed.
            - When the exact words matter (a framing, a commitment, a strong opinion), quote them word for word \
            in quotation marks. Keep quotes short and rare.
            - Use plain words and full sentences.\(instructionsTail(template))
            """
    }
}
