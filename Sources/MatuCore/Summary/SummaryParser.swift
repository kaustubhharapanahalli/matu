import Foundation

/// Turns the model's answer into a validated `Summary`, or refuses.
///
/// Tolerated, because local models do these often and the meaning is intact:
/// a `<think>…</think>` block, ```` ```json ```` fences, prose before or after
/// the object, section titles differing only in case or surrounding spaces,
/// sections out of order, blank owners and labels, notes left out of
/// `filled_notes`, a missing `title` or `people`, and topic points written as
/// plain strings. Two slips are repaired before decoding: a time whose closing
/// quote is missing (`"time": "03:47, …`), and stray characters after the
/// object, such as an extra closing brace.
///
/// Refused with a `SummaryError`, because each would save a summary that is
/// wrong in a way the user cannot see: no JSON object, the wrong shape, a
/// missing, unknown or repeated section, a malformed time, a time outside the
/// meeting, a missing `topics` list, and a `filled_notes` index that is out of
/// range or repeated.
public enum SummaryParser {
    /// Parses and validates one model answer.
    ///
    /// - Parameters:
    ///   - raw: The assistant text, as returned by `ChatModel.complete`.
    ///   - template: The template the prompt used; its `sections` are required.
    ///   - notes: The notes the prompt listed; `filled_notes` indexes into them.
    ///   - duration: Meeting length in seconds; item times must lie in `0...duration`.
    ///   - model: The model ID, stored in `Summary.model` for provenance.
    /// - Returns: A summary with sections in template order (using the
    ///   template's spelling of each title) and one `FilledNote` per note, in
    ///   note order; a note the model did not fill has an empty `detail`.
    /// - Throws: `SummaryError` naming the first problem found.
    public static func parse(_ raw: String, template: SummaryTemplate, notes: [NoteLine],
                             duration: Double, model: String) throws -> Summary {
        let payload = try decode(raw)

        // Sections: match titles to the template, refuse unknown or repeated ones.
        func key(_ title: String) -> String { title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let canonical = Dictionary(template.sections.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        var byTitle: [String: [SummaryItem]] = [:]
        for section in payload.sections {
            guard let title = canonical[key(section.title)] else {
                throw SummaryError.unexpectedSection(section.title.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard byTitle[title] == nil else { throw SummaryError.duplicateSection(title) }
            byTitle[title] = try section.items.map { try item($0, duration: duration) }
        }
        let sections = try template.sections.map { title -> SummarySection in
            guard let items = byTitle[title] else { throw SummaryError.missingSection(title) }
            return SummarySection(title: title, items: items)
        }

        // Filled notes: indexes must be in range and unique.
        var details: [Int: String] = [:]
        for entry in payload.filled_notes ?? [] {
            guard notes.indices.contains(entry.index) else {
                throw SummaryError.noteIndexOutOfRange(entry.index, noteCount: notes.count)
            }
            guard details[entry.index] == nil else { throw SummaryError.duplicateNoteIndex(entry.index) }
            details[entry.index] = entry.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let filled = notes.enumerated().map { i, note in FilledNote(note: note, detail: details[i] ?? "") }

        let topics = Self.inTimeOrder(try payload.topics.map { t in
            SummaryTopic(title: trim(t.title), time: try seconds(t.time, duration: duration),
                         summary: trim(t.summary ?? ""),
                         points: try (t.points ?? []).map { p in
                             let label = trim(p.label ?? "")
                             return SummaryPoint(label: label.isEmpty ? nil : label, text: trim(p.text),
                                                 time: try seconds(p.time, duration: duration))
                         })
        })
        let people = (payload.people ?? []).compactMap { p -> SummaryPerson? in
            let name = trim(p.name)
            return name.isEmpty ? nil : SummaryPerson(name: name, role: trim(p.role ?? ""))
        }

        return Summary(templateID: template.id, title: trim(payload.title ?? ""),
                       overview: trim(payload.overview), people: people, topics: topics,
                       sections: sections, filledNotes: filled, model: model)
    }

    /// Topics sorted by start time. A topic without a time keeps its place
    /// after the timed topic it followed, and untimed topics before any timed
    /// one stay first; ties keep the model's order.
    ///
    /// Why: models sometimes list a late subject first (seen on a meeting of
    /// 8 December 2026), and the summary page reads as the meeting's story.
    static func inTimeOrder(_ topics: [SummaryTopic]) -> [SummaryTopic] {
        var anchor = -Double.infinity
        let keyed = topics.enumerated().map { i, t -> (key: Double, index: Int, topic: SummaryTopic) in
            if let time = t.time { anchor = time }
            return (anchor, i, t)
        }
        return keyed.sorted { $0.key != $1.key ? $0.key < $1.key : $0.index < $1.index }.map(\.topic)
    }

    // MARK: - Extraction

    /// Removes `<think>…</think>` blocks (case-insensitive, possibly several).
    static func stripThinking(_ text: String) -> String {
        var s = text
        while let open = s.range(of: "<think>", options: .caseInsensitive),
              let close = s.range(of: "</think>", options: .caseInsensitive, range: open.upperBound..<s.endIndex) {
            s.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return s
    }

    /// The JSON object text inside `raw`: the content of the first fenced
    /// block if there is one, then from its first `{` to its last `}`.
    static func extractObject(_ raw: String) -> String? {
        var s = stripThinking(raw)
        if let fence = s.range(of: "```") {
            let afterFence = s[fence.upperBound...]
            // Skip the info string (e.g. "json") up to the end of the line.
            let bodyStart = afterFence.firstIndex(of: "\n").map { s.index(after: $0) } ?? afterFence.startIndex
            if let end = s.range(of: "```", range: bodyStart..<s.endIndex) {
                s = String(s[bodyStart..<end.lowerBound])
            }
        }
        guard let first = s.firstIndex(of: "{"), let last = s.lastIndex(of: "}"), first < last else { return nil }
        return String(s[first...(balancedEnd(s, from: first) ?? last)])
    }

    /// The index of the `}` that closes the object opening at `start`,
    /// skipping braces inside strings; `nil` when it never closes (a cut-off
    /// answer), so the caller falls back to the last `}` and the decoder
    /// reports the real problem.
    static func balancedEnd(_ s: String, from start: String.Index) -> String.Index? {
        var depth = 0, inString = false, escaped = false
        var i = start
        while i < s.endIndex {
            let c = s[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 { return i }
            }
            i = s.index(after: i)
        }
        return nil
    }

    /// Adds the closing quote to a time value that lost it, as in
    /// `"time": "03:47, "owner": …` or `"time": "03:47}`. Only a value that is
    /// exactly a time and is followed by `,`, `}` or `]` is touched.
    static func repairTimeQuotes(_ json: String) -> String {
        json.replacingOccurrences(of: #"("time"\s*:\s*"\d{1,2}:\d{2}(?::\d{2})?)(?=\s*[,}\]])"#,
                                  with: "$1\"", options: .regularExpression)
    }

    private struct Payload: Decodable {
        struct Section: Decodable {
            var title: String
            var items: [Item]
        }
        struct Item: Decodable {
            var text: String
            var time: String?
            var owner: String?
        }
        struct Filled: Decodable {
            var index: Int
            var detail: String
        }
        struct Person: Decodable {
            var name: String
            var role: String?
        }
        struct Topic: Decodable {
            var title: String
            var time: String?
            var summary: String?
            var points: [Point]?
        }
        /// A point as an object, or as a plain string (a slip some models make).
        struct Point: Decodable {
            var label: String?
            var text: String
            var time: String?

            private enum Keys: String, CodingKey { case label, text, time }

            init(from decoder: Decoder) throws {
                if let text = try? decoder.singleValueContainer().decode(String.self) {
                    self.text = text
                    return
                }
                let c = try decoder.container(keyedBy: Keys.self)
                label = try c.decodeIfPresent(String.self, forKey: .label)
                text = try c.decode(String.self, forKey: .text)
                time = try c.decodeIfPresent(String.self, forKey: .time)
            }
        }
        var title: String?
        var overview: String
        var people: [Person]?
        var topics: [Topic]
        var sections: [Section]
        var filled_notes: [Filled]?
    }

    private static func decode(_ raw: String) throws -> Payload {
        guard let object = extractObject(raw) else { throw SummaryError.invalidJSON("no JSON object found") }
        do {
            return try JSONDecoder().decode(Payload.self, from: Data(repairTimeQuotes(object).utf8))
        } catch let error as DecodingError {
            throw SummaryError.invalidJSON(describe(error))
        } catch {
            throw SummaryError.invalidJSON("unreadable JSON")
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ c: DecodingError.Context) -> String {
            let p = c.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
            return p.isEmpty ? "top level" : p
        }
        switch error {
        case .keyNotFound(let key, let c): return "missing \"\(key.stringValue)\" at \(path(c))"
        case .typeMismatch(_, let c): return "wrong type at \(path(c))"
        case .valueNotFound(_, let c): return "null value at \(path(c))"
        case .dataCorrupted(let c): return c.codingPath.isEmpty ? "malformed JSON" : "bad value at \(path(c))"
        @unknown default: return "unreadable JSON"
        }
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A validated time in seconds, or `nil` for no time.
    private static func seconds(_ text: String?, duration: Double) throws -> Double? {
        guard let text else { return nil }
        guard let t = SummaryTimestamp.parse(text) else { throw SummaryError.invalidTime(text) }
        guard t >= 0, t <= duration else { throw SummaryError.timeOutOfRange(text, duration: duration) }
        return t
    }

    private static func item(_ item: Payload.Item, duration: Double) throws -> SummaryItem {
        let owner = item.owner.map(trim)
        return SummaryItem(text: trim(item.text), time: try seconds(item.time, duration: duration),
                           owner: (owner?.isEmpty ?? true) ? nil : owner)
    }
}
