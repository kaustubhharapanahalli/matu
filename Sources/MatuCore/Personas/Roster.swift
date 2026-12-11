import Foundation

/// How many voices a track should hold, as told to the voice model.
public enum VoiceCount: Hashable, Sendable {
    /// Nothing is known; the model decides.
    case unknown
    /// At most this many, from the calendar's attendees.
    case atMost(Int)
    /// Exactly this many, from the people the user said were present.
    case exactly(Int)
}

/// Why the people present could not be saved.
public enum RosterError: Error, Hashable, Sendable, CustomStringConvertible {
    /// Nobody was chosen. Skip the question instead.
    case nobody

    /// A sentence for the user.
    public var description: String {
        switch self {
        case .nobody: return "Choose at least one person, or skip the question."
        }
    }
}

/// One person the user chose in "Who was here?".
public enum RosterChoice: Hashable, Sendable {
    /// Someone already in the persona book.
    case person(String)
    /// A name the user typed; a new persona is made unless one has that name.
    case newName(String)
}

/// The people present at a meeting ("Who was here?") and what follows from
/// them.
///
/// Why it exists: without it, the voice model guesses how many people spoke
/// and every voice is compared with every persona the user has ever tagged.
/// Both guesses went wrong on real meetings: one person split into two
/// voices, and a voice named after someone who was not there. The user knows
/// who was there, so Matu asks once when a recording stops.
public enum Roster {
    /// The voice count to give the voice model for one track.
    ///
    /// With the people present known, the count is exact: everyone for the
    /// Room track, everyone but the user for a call's Others track (the user
    /// is on the Me track). Otherwise the calendar's attendees give an upper
    /// bound (the user is not among them, so the Room track adds one), and
    /// with neither there is no count.
    ///
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - track: The track being split into voices.
    /// - Returns: The count.
    public static func voiceCount(for meeting: Meeting, track: Speaker) -> VoiceCount {
        if let present = meeting.present {
            let people = unique(present).filter { track == .room || $0 != Persona.meID }
            if !people.isEmpty { return .exactly(people.count) }
        }
        let attendees = meeting.attendees?.count ?? 0
        guard attendees > 0 else { return .unknown }
        return .atMost(track == .room ? attendees + 1 : attendees)
    }

    /// Saves the people the user chose on the meeting.
    ///
    /// Typed names that match a persona (ignoring case, accents and spacing)
    /// use it; other typed names become new personas. The user comes first,
    /// then the others in the order chosen; repeats count once.
    ///
    /// - Parameters:
    ///   - choices: What the user ticked and typed.
    ///   - meeting: The meeting.
    ///   - book: The persona book; new personas are added only when the
    ///     whole list is valid.
    ///   - now: When new personas are created.
    /// - Returns: The meeting with ``Meeting/present`` set. It is not saved.
    /// - Throws: ``RosterError/nobody`` when nobody is left after blank names
    ///   are dropped; ``PersonaError/unknownPersona(id:)`` for an id not in
    ///   the book.
    public static func confirm(_ choices: [RosterChoice], on meeting: Meeting, book: inout PersonaBook,
                               now: Date) throws -> Meeting {
        var next = book
        var ids: [String] = []
        for choice in choices {
            switch choice {
            case .person(let id):
                guard next.persona(id) != nil else { throw PersonaError.unknownPersona(id: id) }
                ids.append(id)
            case .newName(let raw):
                let name = PersonaBook.oneLine(raw)
                guard !name.isEmpty else { continue }
                ids.append(try next.persona(named: name)?.id ?? next.add(name: name, now: now).id)
            }
        }
        let people = unique(ids)
        guard !people.isEmpty else { throw RosterError.nobody }
        var m = meeting
        m.present = people.filter { $0 == Persona.meID } + people.filter { $0 != Persona.meID }
        book = next
        return m
    }

    /// The people present who are still in the book, in saved order.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - book: The persona book.
    /// - Returns: The personas; empty when the question was not answered.
    public static func people(of meeting: Meeting, in book: PersonaBook) -> [Persona] {
        unique(meeting.present ?? []).compactMap { book.persona($0) }
    }

    /// The people present as one line for the meeting page, such as
    /// "Me, Priya Raman and Sam Lee", in the order saved.
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - book: The persona book; people no longer in it are left out.
    /// - Returns: The line, or `nil` when nobody is known to have been there.
    public static func presentLine(_ meeting: Meeting, book: PersonaBook) -> String? {
        let names = people(of: meeting, in: book).map(\.name)
        return names.isEmpty ? nil : ConsentMessage.joinNames(names)
    }

    static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

/// One row of "Who was here?".
public struct RosterCandidate: Hashable, Sendable {
    /// Where the row came from.
    public enum Source: Hashable, Sendable {
        /// The user.
        case me
        /// The list saved on this meeting.
        case saved
        /// The matched calendar event.
        case calendar
        /// An earlier meeting from the same calendar event, or with the same title.
        case earlierMeeting(id: String)
        /// Typed by the user while answering.
        case typed
    }

    /// The persona; `nil` for a calendar name with no persona yet.
    public var personaID: String?
    /// The name to show.
    public var name: String
    /// The persona's role, if any.
    public var role: String?
    /// Where the row came from.
    public var source: Source
    /// Whether the row starts ticked.
    public var isTicked: Bool

    /// Creates a row.
    public init(personaID: String?, name: String, role: String?, source: Source, isTicked: Bool) {
        self.personaID = personaID
        self.name = name
        self.role = role
        self.source = source
        self.isTicked = isTicked
    }
}

extension RosterCandidate {
    /// The rows after the user types a name: a row already listed under that
    /// name (ignoring case, accents and spaces) is ticked; otherwise a saved
    /// person with that name, or else the new name, is added ticked.
    /// - Parameters:
    ///   - name: The name as typed; blank changes nothing.
    ///   - rows: The rows shown now.
    ///   - book: The persona book.
    /// - Returns: The new rows.
    public static func adding(_ name: String, to rows: [RosterCandidate], book: PersonaBook) -> [RosterCandidate] {
        let line = PersonaBook.oneLine(name)
        guard !line.isEmpty else { return rows }
        var rows = rows
        let saved = book.persona(named: line)
        let key = PersonaBook.nameKey(line)
        if let i = rows.firstIndex(where: { ($0.personaID != nil && $0.personaID == saved?.id)
                                            || PersonaBook.nameKey($0.name) == key }) {
            rows[i].isTicked = true
        } else if let p = saved {
            rows.append(RosterCandidate(personaID: p.id, name: p.name, role: p.role, source: .typed, isTicked: true))
        } else {
            rows.append(RosterCandidate(personaID: nil, name: line, role: nil, source: .typed, isTicked: true))
        }
        return rows
    }

    /// Saved people to offer under "Add a name" as the user types.
    ///
    /// A name that starts with the text comes first, then one with a later
    /// word starting with it, then one containing it anywhere; ties go by
    /// name, then id. Case, accents and extra spaces are ignored. People
    /// whose row is already ticked are left out, so the list only offers
    /// someone not yet marked as present. With nothing typed, everyone not
    /// yet ticked is offered, by name.
    /// - Parameters:
    ///   - text: The text typed so far.
    ///   - rows: The rows shown now.
    ///   - book: The persona book.
    ///   - limit: The most people to return; below one returns none.
    /// - Returns: Deterministic matches, best first.
    public static func matches(_ text: String, rows: [RosterCandidate], book: PersonaBook,
                               limit: Int = 8) -> [Persona] {
        guard limit > 0 else { return [] }
        let query = PersonaBook.nameKey(text)
        let ticked = rows.filter(\.isTicked)
        let tickedIDs = Set(ticked.compactMap(\.personaID))
        let tickedNames = Set(ticked.map { PersonaBook.nameKey($0.name) })
        func rank(_ key: String) -> Int? {
            if query.isEmpty || key.hasPrefix(query) { return 0 }
            if key.split(separator: " ").dropFirst().contains(where: { $0.hasPrefix(query) }) { return 1 }
            return key.contains(query) ? 2 : nil
        }
        let ranked: [(rank: Int, key: String, persona: Persona)] = book.personas.compactMap { p in
            let key = PersonaBook.nameKey(p.name)
            guard !tickedIDs.contains(p.id), !tickedNames.contains(key), let r = rank(key) else { return nil }
            return (r, key, p)
        }
        let sorted = ranked.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.key != b.key ? a.key < b.key : a.persona.id < b.persona.id
        }
        return sorted.prefix(limit).map(\.persona)
    }

    /// One saved person offered as the user types, with whether they are
    /// already in the list.
    public struct TypeAheadMatch: Hashable, Sendable {
        /// How the person stands in the list now.
        public enum State: Hashable, Sendable {
            /// Not in the list: picking adds a ticked row.
            case new
            /// In the list but not ticked: picking ticks that row.
            case listed
            /// In the list and ticked already.
            case ticked
        }
        /// The saved person.
        public let persona: Persona
        /// Their place in the list.
        public let state: State
    }

    /// Saved people to offer as the user types, including people already
    /// listed, marked as such.
    ///
    /// Why: ``matches(_:rows:book:limit:)`` left ticked people out and offered
    /// a listed but unticked person as if new, so typing a name already shown
    /// looked like it would add them twice. Ranking is the same as there.
    /// - Parameters:
    ///   - text: The text typed so far; blank gives none.
    ///   - rows: The rows shown now.
    ///   - book: The persona book.
    ///   - limit: The most people to return; below one returns none.
    /// - Returns: Deterministic matches, best first.
    public static func typeAhead(_ text: String, rows: [RosterCandidate], book: PersonaBook,
                                 limit: Int = 6) -> [TypeAheadMatch] {
        guard limit > 0, !PersonaBook.nameKey(text).isEmpty else { return [] }
        let found = matches(text, rows: [], book: book, limit: limit)
        return found.map { p in
            let key = PersonaBook.nameKey(p.name)
            let row = rows.first { $0.personaID == p.id || PersonaBook.nameKey($0.name) == key }
            let state: TypeAheadMatch.State = row.map { $0.isTicked ? .ticked : .listed } ?? .new
            return TypeAheadMatch(persona: p, state: state)
        }
    }

    /// The answer the ticked rows give, for ``Roster/confirm(_:on:book:now:)``.
    /// - Parameter rows: The rows.
    /// - Returns: A person by id, or a new name for a row with no persona.
    public static func choices(_ rows: [RosterCandidate]) -> [RosterChoice] {
        rows.filter(\.isTicked).map { r in r.personaID.map(RosterChoice.person) ?? .newName(r.name) }
    }
}

/// What "Who was here?" starts with.
public struct RosterSuggestions: Hashable, Sendable {
    /// The rows, the user first.
    public var candidates: [RosterCandidate]
    /// A template to preselect, from an earlier meeting like this one; `nil`
    /// when the meeting already has a template or none was found.
    public var templateID: String?

    /// Creates suggestions.
    public init(candidates: [RosterCandidate], templateID: String?) {
        self.candidates = candidates
        self.templateID = templateID
    }
}

/// Proposes who was at a meeting.
public enum RosterSuggester {
    /// The rows for "Who was here?".
    ///
    /// Rows come in this order, each person once: the user; the list already
    /// saved on the meeting; the calendar event's attendees (matched to a
    /// persona by name, or offered as a new one); the people of the newest
    /// earlier meeting from the same calendar event, or else with the same
    /// title (ignoring case, accents and spacing). An earlier meeting's people
    /// are its saved list or, without one, the personas tagged in it.
    ///
    /// Ticked to start with: with a saved list, exactly that list; otherwise
    /// the user and the calendar's attendees, and the earlier meeting's people
    /// only when the calendar names nobody.
    ///
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - book: The persona book; people no longer in it are left out.
    ///   - earlier: Other meetings, in any order; only those created before
    ///     `meeting` are used.
    ///   - history: Tagged meetings (``PersonaDirectory/history()``).
    /// - Returns: Deterministic suggestions.
    public static func suggestions(for meeting: Meeting, book: PersonaBook, earlier: [Meeting],
                                   history: [TaggedMeeting]) -> RosterSuggestions {
        let saved = meeting.present.map(Roster.unique)
        let previous = earlierLikeThis(meeting, earlier)
        let tags = Dictionary(history.map { ($0.meeting.id, $0.assignments) }, uniquingKeysWith: { a, _ in a })

        var rows: [RosterCandidate] = []
        var seen = Set<String>()
        func add(_ persona: Persona?, name: String, source: RosterCandidate.Source, ticked: Bool) {
            let key = persona.map { "id:" + $0.id } ?? "name:" + PersonaBook.nameKey(name)
            let nameKey = "name:" + PersonaBook.nameKey(persona?.name ?? name)
            guard !PersonaBook.nameKey(name).isEmpty, !seen.contains(key), !seen.contains(nameKey) else { return }
            seen.formUnion([key, nameKey])
            rows.append(RosterCandidate(personaID: persona?.id, name: persona?.name ?? name, role: persona?.role,
                                        source: source, isTicked: ticked))
        }

        add(book.me, name: book.me.name, source: .me, ticked: saved?.contains(Persona.meID) ?? true)
        for id in saved ?? [] { if let p = book.persona(id) { add(p, name: p.name, source: .saved, ticked: true) } }
        let attendees = TagSuggester.attendees(meeting, book)
        for a in attendees {
            add(a.personaID.flatMap { book.persona($0) }, name: a.name, source: .calendar, ticked: saved == nil)
        }
        if let (m, ids) = previous.lazy.compactMap({ m in people(of: m, tags: tags[m.id], book: book).map { (m, $0) } })
            .first {
            for id in ids {
                if let p = book.persona(id) {
                    add(p, name: p.name, source: .earlierMeeting(id: m.id), ticked: saved == nil && attendees.isEmpty)
                }
            }
        }
        let template = meeting.templateID == nil ? previous.lazy.compactMap(\.templateID).first : nil
        return RosterSuggestions(candidates: rows, templateID: template)
    }

    /// Earlier meetings from the same calendar event, newest first, then
    /// those with the same title, newest first.
    static func earlierLikeThis(_ meeting: Meeting, _ all: [Meeting]) -> [Meeting] {
        let before = all.filter { $0.id != meeting.id && $0.createdAt < meeting.createdAt }.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }
        let event = meeting.calendarEventID.map { id in before.filter { $0.calendarEventID == id } } ?? []
        let key = PersonaBook.nameKey(meeting.title)
        let title = key.isEmpty ? [] : before.filter { PersonaBook.nameKey($0.title) == key }
        var seen = Set<String>()
        return (event + title).filter { seen.insert($0.id).inserted }
    }

    /// A meeting's people still in the book: its saved list, else the
    /// personas tagged on its tracks and lines. `nil` when it has none.
    static func people(of m: Meeting, tags: SpeakerAssignments?, book: PersonaBook) -> [String]? {
        let ids = m.present.map(Roster.unique)
            ?? Roster.unique(Speaker.allCases.compactMap { tags?.tracks[$0] }
                + (tags?.lines ?? []).sorted { $0.index < $1.index }.map(\.personaID))
        let known = ids.filter { book.persona($0) != nil }
        return known.isEmpty ? nil : known
    }
}

/// Matches the voices of one track to the people present, one voice per
/// person.
///
/// Rules, applied in order:
/// 1. Only the people present are candidates; on a call's Others track the
///    user is not one (they are on the Me track).
/// 2. Pairs are taken closest first. A pair needs the ``VoiceMatcher``
///    threshold, and the person must lead the voice's next free candidate by
///    its margin, or the voice is left unnamed. A person taken by a closer
///    voice is not free any more.
/// 3. When exactly one voice and one person are left, they go together:
///    the count says so, whatever the voices sound like.
public enum RosterMatcher {
    /// The person of each voice that could be named.
    /// - Parameters:
    ///   - voices: The meeting's `voices.json`; `nil` gives no match.
    ///   - track: The track to match.
    ///   - present: ``Meeting/present``; `nil` gives no match.
    ///   - book: The persona book, with voice samples.
    ///   - matcher: The threshold and margin.
    /// - Returns: Persona id by voice.
    public static func match(voices: MeetingVoices?, track: Speaker, present: [String]?, book: PersonaBook,
                             matcher: VoiceMatcher = defaultMatcher) -> [VoiceKey: String] {
        guard let voices, let present else { return [:] }
        let clusters = Array(Set(voices.turns(on: track).map(\.cluster))).sorted()
        let people = Roster.unique(present).filter { track == .room || $0 != Persona.meID }
            .compactMap { book.persona($0) }.sorted { $0.id < $1.id }
        guard !clusters.isEmpty, !people.isEmpty else { return [:] }

        var scores: [Int: [String: Float]] = [:]
        for c in clusters {
            guard let mean = try? voices.meanEmbedding(of: VoiceKey(track: track, cluster: c)),
                  let probe = VoiceMatcher.unit(mean.vector) else { continue }
            for p in people {
                if let v = VoiceMatcher.voice(of: p, model: mean.model, dimension: probe.count,
                                              trimming: matcher.trimming) {
                    scores[c, default: [:]][p.id] = VoiceMatcher.dot(probe, v)
                }
            }
        }

        var out: [VoiceKey: String] = [:]
        var freeClusters = Set(clusters), freePeople = Set(people.map(\.id))
        while true {
            var pairs: [Pair] = []
            for c in freeClusters {
                for (id, score) in scores[c] ?? [:] where freePeople.contains(id) {
                    pairs.append(Pair(cluster: c, personaID: id, score: score))
                }
            }
            pairs.sort(by: Pair.closerFirst)
            guard let best = pairs.first, best.score >= matcher.threshold else { break }
            let runnerUp = pairs.first { $0.cluster == best.cluster && $0.personaID != best.personaID }
            if let r = runnerUp, best.score - r.score < matcher.margin {
                freeClusters.remove(best.cluster)   // too close to call; leave it unnamed
                continue
            }
            out[VoiceKey(track: track, cluster: best.cluster)] = best.personaID
            freeClusters.remove(best.cluster)
            freePeople.remove(best.personaID)
        }
        let unnamed = clusters.filter { out[VoiceKey(track: track, cluster: $0)] == nil }
        if unnamed.count == 1, freePeople.count == 1, let p = freePeople.first {
            out[VoiceKey(track: track, cluster: unnamed[0])] = p
        }
        return out
    }

    /// One voice and one person, and how alike they sound.
    struct Pair {
        var cluster: Int
        var personaID: String
        var score: Float

        /// Highest score first; ties by cluster, then by persona id, so the
        /// order never depends on dictionary order.
        static func closerFirst(_ a: Pair, _ b: Pair) -> Bool {
            if a.score != b.score { return a.score > b.score }
            if a.cluster != b.cluster { return a.cluster < b.cluster }
            return a.personaID < b.personaID
        }
    }

    /// The default threshold and margin of ``VoiceMatcher``.
    public static let defaultMatcher: VoiceMatcher = {
        guard let m = try? VoiceMatcher() else { preconditionFailure("VoiceMatcher defaults are valid") }
        return m
    }()

    /// The person of each transcript line, from the people present.
    ///
    /// A line takes the person matched to its voice. On a call whose Others
    /// track was not split into voices, and with exactly one person present
    /// besides the user, every Others line is theirs.
    ///
    /// - Parameters:
    ///   - meeting: The meeting.
    ///   - transcript: Its segments.
    ///   - voices: Its `voices.json`, if any.
    ///   - book: The persona book.
    /// - Returns: Persona by line index; empty when the question was not answered.
    public static func lines(of meeting: Meeting, transcript: [TranscriptSegment], voices: MeetingVoices?,
                             book: PersonaBook) -> [Int: Persona] {
        guard meeting.present != nil else { return [:] }
        let lineVoices = LineVoices(transcript: transcript, voices: voices)
        var byVoice: [VoiceKey: String] = [:]
        for track in Set(transcript.map(\.speaker)) where track != .me {
            byVoice.merge(match(voices: voices, track: track, present: meeting.present, book: book)) { a, _ in a }
        }
        var out: [Int: Persona] = [:]
        for i in transcript.indices {
            if let key = lineVoices.voice(ofLine: i), let id = byVoice[key], let p = book.persona(id) { out[i] = p }
        }
        let others = Roster.people(of: meeting, in: book).filter { !$0.isMe }
        let othersSplit = !(voices?.turns(on: .others).isEmpty ?? true)
        if meeting.mode == .call, !othersSplit, others.count == 1 {
            for (i, seg) in transcript.enumerated() where seg.speaker == .others { out[i] = others[0] }
        }
        return out
    }
}

/// Where the speaker changes on one track, for splitting transcript lines.
public enum VoiceBoundaries {
    /// The times at which one voice gives way to another.
    ///
    /// Between two turns of different voices the change is placed in the
    /// middle of the gap; when they overlap, at the start of the later turn.
    /// Turns of the same voice in a row are no change.
    ///
    /// - Parameter turns: One track's turns, in any order.
    /// - Returns: Sorted times in seconds, each once.
    public static func times(in turns: [SpeakerTurn]) -> [Double] {
        let sorted = turns.sorted { ($0.start, $0.end, $0.cluster) < ($1.start, $1.end, $1.cluster) }
        var out: [Double] = []
        for (a, b) in zip(sorted, sorted.dropFirst()) where a.cluster != b.cluster {
            out.append(b.start >= a.end ? (a.end + b.start) / 2 : b.start)
        }
        return Array(Set(out)).sorted()
    }
}
