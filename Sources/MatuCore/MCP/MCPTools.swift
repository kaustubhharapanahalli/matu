import Foundation

// MARK: - Argument specs

/// The type of one tool argument. A single spec produces both the JSON Schema
/// published by `tools/list` and the validation run by `tools/call`, so the
/// two cannot drift apart.
enum ArgumentType: Sendable {
    /// A whole number in `min...max`.
    case integer(min: Int, max: Int, defaultValue: Int)
    /// A string of at least `minLength` characters.
    case string(minLength: Int)
    /// An ISO-8601 calendar date (`2026-11-30`) or a date-time with an offset.
    case date
    /// An array of distinct strings drawn from `values`.
    case stringSet(values: [String])
}

/// One named argument of a tool.
struct ArgumentSpec: Sendable {
    var name: String
    var description: String
    var type: ArgumentType
    var required: Bool = false

    var schema: JSONValue {
        var s: [String: JSONValue] = ["description": .string(description)]
        switch type {
        case .integer(let min, let max, let def):
            s["type"] = .string("integer")
            s["minimum"] = .number(Double(min))
            s["maximum"] = .number(Double(max))
            s["default"] = .number(Double(def))
        case .string(let minLength):
            s["type"] = .string("string")
            s["minLength"] = .number(Double(minLength))
        case .date:
            s["type"] = .string("string")
            s["pattern"] = .string(#"^\d{4}-\d{2}-\d{2}([Tt]\d{2}:\d{2}:\d{2}(\.\d+)?([Zz]|[+-]\d{2}:\d{2}))?$"#)
        case .stringSet(let values):
            s["type"] = .string("array")
            s["items"] = .object(["type": .string("string"), "enum": .array(values.map(JSONValue.string))])
            s["uniqueItems"] = .bool(true)
        }
        return .object(s)
    }
}

/// Arguments that passed validation, by name.
struct ValidatedArguments: Sendable {
    var integers: [String: Int] = [:]
    var strings: [String: String] = [:]
    var dates: [String: Date] = [:]
    var sets: [String: [String]] = [:]
}

// MARK: - Tools

/// What a tool run produced: structured content, or a failure reason.
enum ToolOutcome: Sendable {
    case success(JSONValue)
    case failure(String)
}

/// One MCP tool: its published definition and its implementation.
struct MCPTool: Sendable {
    var name: String
    var title: String
    var description: String
    var arguments: [ArgumentSpec]
    var run: @Sendable (ValidatedArguments, MCPToolContext) throws -> ToolOutcome

    /// The entry in a `tools/list` result.
    var definition: JSONValue {
        var properties: [String: JSONValue] = [:]
        for arg in arguments { properties[arg.name] = arg.schema }
        var schema: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        let required = arguments.filter(\.required).map { JSONValue.string($0.name) }
        if !required.isEmpty { schema["required"] = .array(required) }
        return .object([
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": .object(schema),
            "annotations": .object([
                "title": .string(title),
                "readOnlyHint": .bool(true),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(true),
                "openWorldHint": .bool(false),
            ]),
        ])
    }

    /// Checks `arguments` against the specs.
    /// - Throws: `JSONRPCError` with code -32602 naming the first broken rule.
    func validate(_ arguments: [String: JSONValue], timeZone: TimeZone) throws -> ValidatedArguments {
        let known = Set(self.arguments.map(\.name))
        if let unknown = arguments.keys.sorted().first(where: { !known.contains($0) }) {
            throw JSONRPCError.invalidParams("\(name): unknown argument \"\(unknown)\"; allowed: \(self.arguments.map(\.name).joined(separator: ", "))")
        }
        var out = ValidatedArguments()
        for spec in self.arguments {
            guard let value = arguments[spec.name] else {
                if spec.required { throw JSONRPCError.invalidParams("\(name): missing required argument \"\(spec.name)\"") }
                if case .integer(_, _, let def) = spec.type { out.integers[spec.name] = def }
                continue
            }
            let bad = { (why: String) in JSONRPCError.invalidParams("\(name): argument \"\(spec.name)\" \(why)") }
            switch spec.type {
            case .integer(let min, let max, _):
                guard case .number(let d) = value, let i = value.intValue, Double(i) == d else {
                    throw bad("must be an integer")
                }
                guard (min...max).contains(i) else { throw bad("must be between \(min) and \(max)") }
                out.integers[spec.name] = i
            case .string(let minLength):
                guard let s = value.stringValue else { throw bad("must be a string") }
                guard s.count >= minLength else { throw bad("must be at least \(minLength) character(s)") }
                out.strings[spec.name] = s
            case .date:
                guard let s = value.stringValue else { throw bad("must be a string") }
                guard let date = MCPDates.parse(s, timeZone: timeZone) else {
                    throw bad("must be an ISO-8601 date (2026-11-30) or a date-time with an offset (2026-11-30T09:00:00Z)")
                }
                out.dates[spec.name] = date
            case .stringSet(let values):
                guard let items = value.arrayValue else { throw bad("must be an array of strings") }
                var seen: [String] = []
                for item in items {
                    guard let s = item.stringValue, values.contains(s) else {
                        throw bad("items must be one of \(values.joined(separator: ", "))")
                    }
                    guard !seen.contains(s) else { throw bad("lists \"\(s)\" twice") }
                    seen.append(s)
                }
                out.sets[spec.name] = seen
            }
        }
        return out
    }
}

/// What a tool may use: the store, read-only, and the time zone for dates.
struct MCPToolContext: Sendable {
    var store: MeetingStore
    var timeZone: TimeZone
}

// MARK: - Dates

/// Reads and writes the ISO-8601 dates of tool arguments and results.
enum MCPDates {
    /// A bare date is midnight of that day in `timeZone`; a date-time needs an
    /// offset. Impossible dates (2026-02-30) are rejected.
    static func parse(_ text: String, timeZone: TimeZone) -> Date? {
        if text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
            guard let date = calendar.date(from: components) else { return nil }
            let back = calendar.dateComponents([.year, .month, .day], from: date)
            guard back.year == parts[0], back.month == parts[1], back.day == parts[2] else { return nil }
            return date
        }
        guard text.range(of: #"^\d{4}-\d{2}-\d{2}[Tt]\d{2}:\d{2}:\d{2}(\.\d+)?([Zz]|[+-]\d{2}:\d{2})$"#,
                         options: .regularExpression) != nil else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter.date(from: text.uppercased())
    }

    static func format(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }
}

// MARK: - The three tools

/// The tools the Matu MCP server offers: `list_meetings`, `get_meeting`
/// and `search_meetings`.
enum MatuTools {
    static let parts = ["summary", "notes", "transcript"]

    static let all: [MCPTool] = [listMeetings, getMeeting, searchMeetings]

    static let listMeetings = MCPTool(
        name: "list_meetings",
        title: "List meetings",
        description: "Lists recorded meetings, newest first, with id, title, date, duration, capture mode and status. Folders that could not be read are listed separately under problems.",
        arguments: [
            ArgumentSpec(name: "limit", description: "The most meetings to return (newest first).",
                         type: .integer(min: 1, max: 1000, defaultValue: 50)),
            ArgumentSpec(name: "since", description: "Only meetings that started at or after this ISO-8601 date (midnight in the server's time zone) or date-time with an offset.",
                         type: .date),
        ],
        run: { args, ctx in
            let listing = try ctx.store.list()
            var meetings = listing.meetings
            if let since = args.dates["since"] { meetings = meetings.filter { $0.createdAt >= since } }
            let matched = meetings.count
            let limit = args.integers["limit"] ?? 50
            return .success(.object([
                "meetings": .array(meetings.prefix(limit).map { summary($0, ctx) }),
                "matched": .number(Double(matched)),
                "total": .number(Double(listing.meetings.count)),
                "problems": problems(listing.problems),
            ]))
        })

    static let getMeeting = MCPTool(
        name: "get_meeting",
        title: "Get a meeting",
        description: "Returns one meeting's metadata and the text of its summary (summary.md), notes (notes.md) and transcript (transcript.md). A part that is missing or empty is marked not available with the reason.",
        arguments: [
            ArgumentSpec(name: "id", description: "The meeting id, as given by list_meetings or search_meetings.",
                         type: .string(minLength: 1), required: true),
            ArgumentSpec(name: "include", description: "Which parts to return. Defaults to all three; an empty list returns metadata only.",
                         type: .stringSet(values: parts)),
        ],
        run: { args, ctx in
            let id = args.strings["id"]!
            let meeting = try ctx.store.load(id: id)
            var out: [String: JSONValue] = ["meeting": detail(meeting, ctx)]
            if case .object(var o) = out["meeting"]! {
                switch speakers(of: meeting, ctx) {
                case .tagged(let attribution):
                    o["speakers"] = .array(attribution.participants.map { p in
                        var e: [String: JSONValue] = ["name": .string(p.name)]
                        if let r = p.role { e["role"] = .string(r) }
                        if let id = p.personaID { e["personaId"] = .string(id) }
                        return .object(e)
                    })
                case .problem(let why): o["speakersProblem"] = .string(why)
                case .untagged: break
                }
                out["meeting"] = .object(o)
            }
            let files: [String: MeetingFile] = ["summary": .summaryMarkdown, "notes": .notesMarkdown,
                                                "transcript": .transcriptMarkdown]
            for part in args.sets["include"] ?? parts {
                out[part] = try readPart(files[part]!, id: id, store: ctx.store)
            }
            return .success(.object(out))
        })

    static let searchMeetings = MCPTool(
        name: "search_meetings",
        title: "Search meetings",
        description: "Searches titles, transcripts, notes and summaries for all the words of the query (case- and accent-insensitive). Returns hits with the meeting id, title, field, a snippet and the time in the meeting as mm:ss.",
        arguments: [
            ArgumentSpec(name: "query", description: "Words to look for; every word must appear in the same title, transcript segment, note line or summary item.",
                         type: .string(minLength: 1), required: true),
            ArgumentSpec(name: "limit", description: "The most hits to return.",
                         type: .integer(min: 1, max: 200, defaultValue: 20)),
        ],
        run: { args, ctx in
            let query = args.strings["query"]!
            let report = try MeetingSearch(store: ctx.store).searchReport(query, limit: args.integers["limit"] ?? 20)
            var names: [String: [String]] = [:]   // meeting id → line names, only for tagged meetings
            let hits: [JSONValue] = report.hits.map { hit in
                var h: [String: JSONValue] = [
                    "meetingId": .string(hit.meetingID),
                    "title": .string(hit.meetingTitle),
                    "date": .string(MCPDates.format(hit.meetingDate, timeZone: ctx.timeZone)),
                    "field": .string(fieldName(hit.field)),
                    "snippet": .string(hit.snippet),
                    "time": hit.time.map { .string(TimeFormat.clock($0)) } ?? .null,
                ]
                if let speaker = hit.speaker { h["speaker"] = .string(speaker.label) }
                if hit.field == .transcript {
                    if names[hit.meetingID] == nil {
                        let m = try? ctx.store.load(id: hit.meetingID)
                        if let m, case .tagged(let a) = speakers(of: m, ctx) { names[hit.meetingID] = a.names }
                        else { names[hit.meetingID] = [] }
                    }
                    if let lineNames = names[hit.meetingID], hit.itemIndex < lineNames.count {
                        h["speakerName"] = .string(lineNames[hit.itemIndex])
                    }
                }
                return .object(h)
            }
            return .success(.object(["query": .string(query), "hits": .array(hits),
                                     "problems": problems(report.problems)]))
        })

    // MARK: Helpers

    enum Speakers {
        case untagged
        case tagged(SpeakerAttribution)
        case problem(String)
    }

    /// A meeting's persona attribution. A meeting with no tags and
    /// default names is `untagged`, so its output is as before personas. An
    /// unreadable `speakers.json` or `personas.json` is reported, never fatal.
    static func speakers(of meeting: Meeting, _ ctx: MCPToolContext) -> Speakers {
        do {
            guard let transcript = try ctx.store.loadTranscript(id: meeting.id) else { return .untagged }
            let attribution = SpeakerAttribution(transcript: transcript,
                                                 assignments: try ctx.store.loadSpeakerAssignments(id: meeting.id),
                                                 book: try PersonaStore(root: ctx.store.root).load(),
                                                 baseNames: MeetingTranscript.baseNames(meeting),
                                                 // An unreadable voices.json only costs the voice names.
                                                 voiceNames: LineVoices(transcript: transcript,
                                                                        voices: try? ctx.store.loadVoices(id: meeting.id)).names)
            return attribution.isTrivial ? .untagged : .tagged(attribution)
        } catch let e as PersonaError {
            return .problem(e.description)
        } catch {
            return .problem(MeetingStore.describe(error))
        }
    }

    static func fieldName(_ field: SearchField) -> String {
        switch field {
        case .title: return "title"
        case .transcript: return "transcript"
        case .notes: return "notes"
        case .summary: return "summary"
        }
    }

    static func summary(_ m: Meeting, _ ctx: MCPToolContext) -> JSONValue {
        var o: [String: JSONValue] = [
            "id": .string(m.id),
            "title": .string(m.title),
            "date": .string(MCPDates.format(m.createdAt, timeZone: ctx.timeZone)),
            "duration": .string(TimeFormat.clock(m.duration)),
            "durationSeconds": .number(m.duration),
            "mode": .string(m.mode.rawValue),
            "status": .string(m.status.rawValue),
        ]
        if let e = m.errorMessage { o["errorMessage"] = .string(e) }
        return .object(o)
    }

    static func detail(_ m: Meeting, _ ctx: MCPToolContext) -> JSONValue {
        guard case .object(var o) = summary(m, ctx) else { return .null }
        o["tags"] = .array(m.tags.map(JSONValue.string))
        if let a = m.attendees { o["attendees"] = .array(a.map(JSONValue.string)) }
        if let s = m.summaryModel { o["summaryModel"] = .string(s) }
        if let t = m.templateID { o["templateID"] = .string(t) }
        if let c = m.calendarEventID { o["calendarEventID"] = .string(c) }
        return .object(o)
    }

    static func problems(_ list: [StoreProblem]) -> JSONValue {
        .array(list.map { .object(["folder": .string($0.folderName), "reason": .string($0.error.description)]) })
    }

    /// Reads one Markdown part. Never returns an empty string as content.
    static func readPart(_ file: MeetingFile, id: String, store: MeetingStore) throws -> JSONValue {
        let url = try store.url(for: file, meetingID: id)
        let name = file.fileName
        func unavailable(_ why: String) -> JSONValue {
            .object(["available": .bool(false), "file": .string(name), "reason": .string("not available: \(name) \(why)")])
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return unavailable("does not exist") }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { return unavailable("could not be read: \(error.localizedDescription)") }
        guard let text = String(data: data, encoding: .utf8) else { return unavailable("is not valid UTF-8 text") }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return unavailable("is empty") }
        return .object(["available": .bool(true), "file": .string(name), "text": .string(text)])
    }
}
