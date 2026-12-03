import Foundation

/// Turns the model's answer into a validated `Summary`, or refuses.
///
/// Tolerated, because local models do these often and the meaning is intact:
/// a `<think>…</think>` block, ```` ```json ```` fences, prose before or after
/// the object, section titles differing only in case or surrounding spaces,
/// sections out of order, blank owners, and notes left out of `filled_notes`.
///
/// Refused with a `SummaryError`, because each would save a summary that is
/// wrong in a way the user cannot see: no JSON object, the wrong shape, a
/// missing, unknown or repeated section, a malformed time, a time outside the
/// meeting, and a `filled_notes` index that is out of range or repeated.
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

        return Summary(templateID: template.id,
                       overview: payload.overview.trimmingCharacters(in: .whitespacesAndNewlines),
                       sections: sections, filledNotes: filled, model: model)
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
        return String(s[first...last])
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
        var overview: String
        var sections: [Section]
        var filled_notes: [Filled]?
    }

    private static func decode(_ raw: String) throws -> Payload {
        guard let object = extractObject(raw) else { throw SummaryError.invalidJSON("no JSON object found") }
        do {
            return try JSONDecoder().decode(Payload.self, from: Data(object.utf8))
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

    private static func item(_ item: Payload.Item, duration: Double) throws -> SummaryItem {
        var seconds: Double?
        if let text = item.time {
            guard let t = SummaryTimestamp.parse(text) else { throw SummaryError.invalidTime(text) }
            guard t >= 0, t <= duration else { throw SummaryError.timeOutOfRange(text, duration: duration) }
            seconds = t
        }
        let owner = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SummaryItem(text: item.text.trimmingCharacters(in: .whitespacesAndNewlines),
                           time: seconds, owner: (owner?.isEmpty ?? true) ? nil : owner)
    }
}
