import Foundation

/// Which part of a meeting a search hit came from. The raw value is the order
/// hits of one meeting are listed in.
public enum SearchField: Int, Hashable, Sendable, CaseIterable, Comparable {
    case title
    case transcript
    case notes
    case summary

    /// Orders fields by `rawValue`, the order hits of one meeting are listed in.
    public static func < (lhs: SearchField, rhs: SearchField) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Errors thrown by `MeetingSearch`.
public enum SearchError: Error, Hashable, Sendable {
    /// `limit` was negative.
    case invalidLimit(Int)
}

/// One matching item: a title, a transcript segment, a note line, or a summary item.
public struct SearchHit: Hashable, Sendable {
    /// The meeting the hit is in.
    public var meetingID: String
    /// That meeting's title.
    public var meetingTitle: String
    /// That meeting's date.
    public var meetingDate: Date
    /// The part of the meeting that matched.
    public var field: SearchField
    /// The matching text with about 60 characters of context either side. Line
    /// breaks become spaces; `…` marks a cut at either end.
    public var snippet: String
    /// Where each query word was first found, as ranges into `snippet`, in
    /// query-word order.
    public var matchRanges: [Range<String.Index>]
    /// Seconds into the meeting: segment start for transcript hits, the item's
    /// time for timed summary items and filled notes. `nil` otherwise.
    public var time: Double?
    /// Who spoke, for transcript hits; `nil` otherwise.
    public var speaker: Speaker?
    /// Position of the item within its field: the segment or note-line index;
    /// for the summary, 0 is the overview, then section items in order, then
    /// filled notes. Always 0 for the title.
    public var itemIndex: Int

    /// Creates a hit.
    public init(meetingID: String, meetingTitle: String, meetingDate: Date, field: SearchField,
                snippet: String, matchRanges: [Range<String.Index>], time: Double?,
                speaker: Speaker?, itemIndex: Int) {
        self.meetingID = meetingID
        self.meetingTitle = meetingTitle
        self.meetingDate = meetingDate
        self.field = field
        self.snippet = snippet
        self.matchRanges = matchRanges
        self.time = time
        self.speaker = speaker
        self.itemIndex = itemIndex
    }
}

/// Hits plus every meeting or file search could not read.
public struct SearchReport: Hashable, Sendable {
    /// The matching items.
    public var hits: [SearchHit]
    /// Unreadable meetings (from `MeetingStore.list()`) and unreadable
    /// transcript, notes or summary files, in folder-name order.
    public var problems: [StoreProblem]

    /// Creates a report.
    public init(hits: [SearchHit], problems: [StoreProblem]) {
        self.hits = hits
        self.problems = problems
    }
}

/// Full-text search across all meetings' titles, transcripts, notes and summaries.
///
/// Reads the files through `MeetingStore` on every call; there is no index.
/// Matching is case-, diacritic- and width-insensitive substring matching (with
/// ø, ł, ß, æ and similar letters folded to plain Latin letters too), and
/// every word of the query must occur in the same item.
///
/// ```swift
/// let hits = try MeetingSearch(store: store).search("budget priya")
/// ```
public struct MeetingSearch: Sendable {
    /// The store whose meetings are searched.
    public let store: MeetingStore

    /// Characters of context kept on each side of the matched span.
    static let context = 60

    /// - Parameter store: The store whose meetings are searched.
    public init(store: MeetingStore) {
        self.store = store
    }

    /// Searches every meeting.
    ///
    /// Unreadable meetings or files are skipped here; use `searchReport` to
    /// see them (the app should, so a corrupt meeting never just vanishes).
    /// - Parameters:
    ///   - query: Words separated by whitespace. Empty or blank gives no hits.
    ///   - limit: The most hits to return, after ordering.
    /// - Returns: Hits ordered by meeting date (newest first, ties by id
    ///   descending), then field, then time (untimed first), then item index.
    /// - Throws: `SearchError.invalidLimit` for a negative limit; `StoreError`
    ///   if the store root itself cannot be read.
    public func search(_ query: String, limit: Int = 50) throws -> [SearchHit] {
        try searchReport(query, limit: limit).hits
    }

    /// Searches every meeting and reports what could not be read.
    /// - Parameters:
    ///   - query: Words separated by whitespace. Empty or blank gives no hits.
    ///   - limit: The most hits to return, after ordering.
    /// - Returns: The ordered hits and the problems met.
    /// - Throws: `SearchError.invalidLimit`, or `StoreError` for an unreadable root.
    public func searchReport(_ query: String, limit: Int = 50) throws -> SearchReport {
        guard limit >= 0 else { throw SearchError.invalidLimit(limit) }
        let words = query.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
        guard !words.isEmpty else { return SearchReport(hits: [], problems: []) }

        let listing = try store.list()
        var problems = listing.problems
        var hits: [SearchHit] = []

        for meeting in listing.meetings {
            func add(_ field: SearchField, _ text: String, index: Int, time: Double?, speaker: Speaker?) {
                guard let (snippet, ranges) = Self.match(words, in: text) else { return }
                hits.append(SearchHit(meetingID: meeting.id, meetingTitle: meeting.title,
                                      meetingDate: meeting.createdAt, field: field, snippet: snippet,
                                      matchRanges: ranges, time: time, speaker: speaker, itemIndex: index))
            }
            func attempt<T>(_ load: () throws -> T?) -> T? {
                do { return try load() } catch let error as StoreError {
                    problems.append(StoreProblem(folderName: meeting.id, error: error))
                } catch {
                    problems.append(StoreProblem(folderName: meeting.id,
                                                 error: .rootUnreadable(path: store.root.path, reason: "\(error)")))
                }
                return nil
            }

            add(.title, meeting.title, index: 0, time: nil, speaker: nil)

            if let segments = attempt({ try store.loadTranscript(id: meeting.id) }) {
                for (i, s) in segments.enumerated() {
                    add(.transcript, s.text, index: i, time: s.start, speaker: s.speaker)
                }
            }
            if let lines = attempt({ try store.loadNotes(id: meeting.id) }) {
                for (i, line) in lines.enumerated() {
                    add(.notes, line.text, index: i, time: nil, speaker: nil)
                }
            }
            if let summary = attempt({ try store.loadSummary(id: meeting.id) }) {
                var index = 0
                add(.summary, summary.overview, index: index, time: nil, speaker: nil)
                for topic in summary.topics {
                    index += 1
                    add(.summary, "\(topic.title): \(topic.summary)", index: index, time: topic.time, speaker: nil)
                    for point in topic.points {
                        index += 1
                        let text = point.label.map { "\($0): \(point.text)" } ?? point.text
                        add(.summary, text, index: index, time: point.time, speaker: nil)
                    }
                }
                for section in summary.sections {
                    for item in section.items {
                        index += 1
                        let text = item.owner.map { "\(item.text) (\($0))" } ?? item.text
                        add(.summary, text, index: index, time: item.time, speaker: nil)
                    }
                }
                for filled in summary.filledNotes {
                    index += 1
                    add(.summary, "\(filled.note.text): \(filled.detail)", index: index,
                        time: filled.note.time, speaker: nil)
                }
            }
        }

        hits.sort(by: Self.order)
        problems.sort { $0.folderName < $1.folderName }
        return SearchReport(hits: Array(hits.prefix(limit)), problems: problems)
    }

    static func order(_ a: SearchHit, _ b: SearchHit) -> Bool {
        if a.meetingDate != b.meetingDate { return a.meetingDate > b.meetingDate }
        if a.meetingID != b.meetingID { return a.meetingID > b.meetingID }
        if a.field != b.field { return a.field < b.field }
        switch (a.time, b.time) {
        case (nil, .some): return true
        case (.some, nil): return false
        case let (.some(x), .some(y)) where x != y: return x < y
        default: return a.itemIndex < b.itemIndex
        }
    }

    /// Finds every word in `text`; returns the snippet and the ranges in it, or
    /// `nil` if any word is missing.
    static func match(_ words: [String], in text: String) -> (String, [Range<String.Index>])? {
        let characters = Array(text)
        let haystack = Folded(characters)
        var offsets: [(Int, Int)] = []
        for word in words {
            let needle = Folded(Array(word)).scalars
            guard !needle.isEmpty, let r = haystack.find(needle) else { return nil }
            offsets.append(r)
        }
        let first = offsets.map(\.0).min()!
        let last = offsets.map(\.1).max()!
        let start = max(0, first - context)
        let end = min(characters.count, last + context)
        let lead = start > 0 ? "…" : ""
        let tail = end < characters.count ? "…" : ""
        // Replacing one Character with one keeps every offset valid ("\r\n" is one Character).
        let body = characters[start..<end].map { $0.isNewline ? " " : $0 }
        let snippet = lead + String(body) + tail
        let shift = lead.count - start
        let ranges = offsets.map { lower, upper -> Range<String.Index> in
            let l = snippet.index(snippet.startIndex, offsetBy: lower + shift)
            let u = snippet.index(snippet.startIndex, offsetBy: upper + shift)
            return l..<u
        }
        return (snippet, ranges)
    }

    /// Letters Foundation's diacritic folding leaves alone because Unicode
    /// gives them no decomposition, mapped to what a person would type.
    static let extraFolds: [Character: String] = [
        "ø": "o", "ł": "l", "đ": "d", "ð": "d", "ħ": "h", "ŧ": "t", "ı": "i",
        "æ": "ae", "œ": "oe", "ß": "ss", "þ": "th",
    ]

    /// A text folded for matching (case, diacritics, width, plus `extraFolds`),
    /// with each folded scalar mapped back to the Character it came from.
    struct Folded {
        var scalars: [Unicode.Scalar] = []
        var origin: [Int] = []

        init(_ characters: [Character]) {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
            for (i, c) in characters.enumerated() {
                var folded = String(c).folding(options: options, locale: nil)
                folded = String(folded.flatMap { MeetingSearch.extraFolds[$0] ?? String($0) })
                for scalar in folded.unicodeScalars {
                    scalars.append(scalar)
                    origin.append(i)
                }
            }
        }

        /// The first occurrence of `needle`, as a Character-offset range of the original text.
        func find(_ needle: [Unicode.Scalar]) -> (Int, Int)? {
            guard needle.count <= scalars.count else { return nil }
            for i in 0...(scalars.count - needle.count) where scalars[i] == needle[0] {
                if scalars[i..<(i + needle.count)].elementsEqual(needle) {
                    return (origin[i], origin[i + needle.count - 1] + 1)
                }
            }
            return nil
        }
    }
}
