import Foundation
import Testing
@testable import MatuCore

/// Unit, guard and determinism tests for "Who was here?": the list of people
/// present, the voice count it gives the voice model, and matching voices to
/// the people present.
@Suite("Roster")
struct RosterTests {
    static let t0 = PersonaFixtures.t0
    static let priya = "p-00000001", sam = "p-00000002"

    static func meeting(_ id: String = "m-now", title: String = "Advisor sync", mode: CaptureMode = .call,
                        attendees: [String]? = nil, event: String? = nil, present: [String]? = nil,
                        templateID: String? = nil, at: Date = t0) -> Meeting {
        var m = Meeting(id: id, title: title, createdAt: at, mode: mode, status: .ready, templateID: templateID,
                        attendees: attendees, calendarEventID: event)
        m.present = present
        return m
    }

    // MARK: Saved on the meeting

    @Test("the people present round-trip through meeting.json; a file without them still loads")
    func presentCoding() throws {
        let m = Self.meeting(present: ["me", Self.priya])
        let back = try JSONDecoder().decode(Meeting.self, from: JSONEncoder().encode(m))
        #expect(back.present == ["me", Self.priya])
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.meeting())) as! [String: Any]
        old.removeValue(forKey: "present")
        let legacy = try JSONDecoder().decode(Meeting.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(legacy.present == nil)
    }

    // MARK: Voice count

    @Test("with the people present known, the count is exact: everyone in the room, everyone but me on a call")
    func exactCount() {
        let present = ["me", Self.priya, Self.sam]
        #expect(Roster.voiceCount(for: Self.meeting(mode: .inPerson, present: present), track: .room) == .exactly(3))
        #expect(Roster.voiceCount(for: Self.meeting(present: present), track: .others) == .exactly(2))
        // The user away from a call: everyone listed is on the Others track.
        #expect(Roster.voiceCount(for: Self.meeting(present: [Self.priya]), track: .others) == .exactly(1))
    }

    @Test("without the people present, the calendar gives an upper bound, and nothing gives no count")
    func boundCount() {
        #expect(Roster.voiceCount(for: Self.meeting(attendees: ["A", "B"]), track: .others) == .atMost(2))
        #expect(Roster.voiceCount(for: Self.meeting(mode: .inPerson, attendees: ["A", "B"]), track: .room) == .atMost(3))
        #expect(Roster.voiceCount(for: Self.meeting(), track: .others) == .unknown)
        #expect(Roster.voiceCount(for: Self.meeting(attendees: []), track: .others) == .unknown)
    }

    @Test("guard: a list with only me on a call, or an empty list, is no exact count; duplicates count once")
    func countGuards() {
        #expect(Roster.voiceCount(for: Self.meeting(attendees: ["A"], present: ["me"]), track: .others) == .atMost(1))
        #expect(Roster.voiceCount(for: Self.meeting(present: []), track: .others) == .unknown)
        #expect(Roster.voiceCount(for: Self.meeting(present: [Self.priya, Self.priya, "me"]), track: .others)
            == .exactly(1))
    }

    // MARK: Suggestions

    @Test("me first and ticked, then calendar attendees ticked, matched to people by name or offered as new")
    func suggestFromCalendar() throws {
        let book = try PersonaFixtures.book()
        let s = RosterSuggester.suggestions(for: Self.meeting(attendees: ["priya raman", "Ana Ortiz", "Ana Ortiz"]),
                                            book: book, earlier: [], history: [])
        #expect(s.candidates.map(\.name) == ["Me", "Priya Raman", "Ana Ortiz"])
        #expect(s.candidates.map(\.personaID) == ["me", Self.priya, nil])
        #expect(s.candidates.allSatisfy { $0.isTicked })
        #expect(s.candidates[1].role == "advisor")
    }

    @Test("an earlier meeting with the same title adds its people; ticked only when the calendar names nobody")
    func suggestFromEarlier() throws {
        let book = try PersonaFixtures.book()
        let before = Self.t0.addingTimeInterval(-86_400)
        let older = Self.meeting("m-old", title: "advisor  SYNC", present: ["me", Self.sam], at: before)
        let none = RosterSuggester.suggestions(for: Self.meeting(), book: book, earlier: [older], history: [])
        #expect(none.candidates.map(\.personaID) == ["me", Self.sam])
        #expect(none.candidates.map(\.isTicked) == [true, true])
        let withCalendar = RosterSuggester.suggestions(for: Self.meeting(attendees: ["Priya Raman"]), book: book,
                                                       earlier: [older], history: [])
        #expect(withCalendar.candidates.map(\.personaID) == ["me", Self.priya, Self.sam])
        #expect(withCalendar.candidates.map(\.isTicked) == [true, true, false])
    }

    @Test("an earlier meeting without a list gives the people tagged in it; the same calendar event wins over the title")
    func suggestFromTags() throws {
        let book = try PersonaFixtures.book()
        let before = Self.t0.addingTimeInterval(-86_400)
        let sameEvent = Self.meeting("m-ev", title: "Other title", event: "ev-1", at: before.addingTimeInterval(-60))
        let sameTitle = Self.meeting("m-ti", present: [Self.priya], at: before)
        let tags = SpeakerAssignments(tracks: [.others: Self.sam])
        let s = RosterSuggester.suggestions(for: Self.meeting(event: "ev-1"), book: book,
                                            earlier: [sameEvent, sameTitle],
                                            history: [TaggedMeeting(meeting: sameEvent, assignments: tags)])
        #expect(s.candidates.map(\.personaID) == ["me", Self.sam])
    }

    @Test("a saved list is shown as saved: exactly those ticked, the rest offered")
    func suggestSaved() throws {
        let book = try PersonaFixtures.book()
        let s = RosterSuggester.suggestions(for: Self.meeting(attendees: ["Sam Lee"], present: [Self.priya]),
                                            book: book, earlier: [], history: [])
        #expect(s.candidates.map(\.personaID) == ["me", Self.priya, Self.sam])
        #expect(s.candidates.map(\.isTicked) == [false, true, false])
    }

    @Test("the template of the newest earlier meeting with the same title is suggested when none is chosen")
    func suggestTemplate() throws {
        let book = try PersonaFixtures.book()
        let a = Self.meeting("m-a", templateID: "one-to-one", at: Self.t0.addingTimeInterval(-200))
        let b = Self.meeting("m-b", templateID: "standup", at: Self.t0.addingTimeInterval(-100))
        let later = Self.meeting("m-c", templateID: "general", at: Self.t0.addingTimeInterval(100))
        #expect(RosterSuggester.suggestions(for: Self.meeting(), book: book, earlier: [a, b, later], history: [])
            .templateID == "standup")
        #expect(RosterSuggester.suggestions(for: Self.meeting(templateID: "general"), book: book, earlier: [a, b],
                                            history: []).templateID == nil)
    }

    @Test("guard: people deleted from the book since an earlier meeting are not suggested")
    func suggestSkipsDeleted() throws {
        let book = try PersonaFixtures.book()
        let older = Self.meeting("m-old", present: ["me", "p-gone"], at: Self.t0.addingTimeInterval(-60))
        let s = RosterSuggester.suggestions(for: Self.meeting(), book: book, earlier: [older], history: [])
        #expect(s.candidates.map(\.personaID) == ["me"])
    }

    @Test("determinism: the order of earlier meetings does not change the suggestions")
    func suggestDeterministic() throws {
        let book = try PersonaFixtures.book()
        let x = Self.meeting("m-x", present: [Self.priya], at: Self.t0.addingTimeInterval(-60))
        let y = Self.meeting("m-y", present: [Self.sam], at: Self.t0.addingTimeInterval(-60))
        let one = RosterSuggester.suggestions(for: Self.meeting(), book: book, earlier: [x, y], history: [])
        let two = RosterSuggester.suggestions(for: Self.meeting(), book: book, earlier: [y, x], history: [])
        #expect(one == two)
    }

    // MARK: Confirming

    @Test("confirming saves the ticked people, me first, and adds a new person for a typed name")
    func confirm() throws {
        var book = try PersonaFixtures.book()
        let m = try Roster.confirm([.person(Self.sam), .newName("  Ana  Ortiz "), .person("me"), .newName("priya raman")],
                                   on: Self.meeting(), book: &book, now: Self.t0)
        let ana = try #require(book.persona(named: "Ana Ortiz"))
        #expect(m.present == ["me", Self.sam, ana.id, Self.priya])
        #expect(book.personas.count == 4)
    }

    @Test("guard: confirming nobody, or a person not in the book, is refused")
    func confirmGuards() throws {
        var book = try PersonaFixtures.book()
        #expect(throws: RosterError.nobody) { try Roster.confirm([], on: Self.meeting(), book: &book, now: Self.t0) }
        #expect(throws: RosterError.nobody) {
            try Roster.confirm([.newName("   ")], on: Self.meeting(), book: &book, now: Self.t0)
        }
        #expect(throws: PersonaError.unknownPersona(id: "p-gone")) {
            try Roster.confirm([.person("p-gone")], on: Self.meeting(), book: &book, now: Self.t0)
        }
        #expect(book == (try PersonaFixtures.book()))
    }

    // MARK: Adding a name in the question

    static func rows() -> [RosterCandidate] {
        [RosterCandidate(personaID: "me", name: "Me", role: nil, source: .me, isTicked: true),
         RosterCandidate(personaID: nil, name: "Ana Ortiz", role: nil, source: .calendar, isTicked: false)]
    }

    @Test("typing a name already listed ticks that row, ignoring case and spaces, and adds nothing")
    func addListed() throws {
        let rows = RosterCandidate.adding("  ana   ORTIZ ", to: Self.rows(), book: try PersonaFixtures.book())
        #expect(rows.count == 2)
        #expect(rows[1].isTicked && rows[1].name == "Ana Ortiz")
    }

    @Test("typing the name of a saved person adds them ticked, with their id and role")
    func addSaved() throws {
        let book = try PersonaFixtures.book()
        let rows = RosterCandidate.adding("priya raman", to: Self.rows(), book: book)
        let last = try #require(rows.last)
        #expect(rows.count == 3)
        #expect(last.personaID == Self.priya && last.name == book.persona(Self.priya)?.name)
        #expect(last.role == book.persona(Self.priya)?.role && last.isTicked && last.source == .typed)
    }

    @Test("typing a new name adds it ticked, with no id, as one line")
    func addNew() throws {
        let rows = RosterCandidate.adding(" Lee\nChen ", to: Self.rows(), book: try PersonaFixtures.book())
        #expect(rows.last == RosterCandidate(personaID: nil, name: "Lee Chen", role: nil, source: .typed, isTicked: true))
    }

    @Test("guard: a blank name changes nothing")
    func addBlank() throws {
        #expect(RosterCandidate.adding("   ", to: Self.rows(), book: try PersonaFixtures.book()) == Self.rows())
    }

    // MARK: Shown on the meeting page

    @Test("the meeting page names the people present in the saved order, and nothing when unanswered")
    func presentLine() throws {
        let book = try PersonaFixtures.book()
        #expect(Roster.presentLine(Self.meeting(present: ["me", Self.priya, Self.sam]), book: book)
            == "Me, Priya Raman and Sam Lee")
        #expect(Roster.presentLine(Self.meeting(present: [Self.sam]), book: book) == "Sam Lee")
        #expect(Roster.presentLine(Self.meeting(), book: book) == nil)
        #expect(Roster.presentLine(Self.meeting(present: []), book: book) == nil)
    }

    @Test("guard: people deleted from the book are left out; nobody left is no line")
    func presentLineGuard() throws {
        let book = try PersonaFixtures.book()
        #expect(Roster.presentLine(Self.meeting(present: ["p-gone", Self.priya]), book: book) == "Priya Raman")
        #expect(Roster.presentLine(Self.meeting(present: ["p-gone"]), book: book) == nil)
    }

    // MARK: Picking from saved people

    /// Me, Priya Raman, Sam Lee, Ana Ortiz and Samira Khan.
    static func bigBook() throws -> PersonaBook {
        var b = try PersonaFixtures.book()
        try b.add(name: "Ana Ortiz", now: t0, id: "p-00000003")
        try b.add(name: "Samira Khan", role: "student", now: t0, id: "p-00000004")
        return b
    }

    @Test("typed text offers saved people: name starts first, then a later word, then anywhere in the name")
    func pickRanking() throws {
        let book = try Self.bigBook()
        let none: [RosterCandidate] = []
        #expect(RosterCandidate.matches("sam", rows: none, book: book).map(\.name) == ["Sam Lee", "Samira Khan"])
        #expect(RosterCandidate.matches("k", rows: none, book: book).map(\.name) == ["Samira Khan"])
        #expect(RosterCandidate.matches("ira", rows: none, book: book).map(\.name) == ["Samira Khan"])
        #expect(RosterCandidate.matches("lee", rows: none, book: book).map(\.name) == ["Sam Lee"])
        #expect(RosterCandidate.matches("o", rows: none, book: book).map(\.name) == ["Ana Ortiz"])
    }

    @Test("matching ignores case, accents and extra spaces")
    func pickFolding() throws {
        var book = try Self.bigBook()
        try book.add(name: "José Núñez", now: Self.t0, id: "p-00000005")
        #expect(RosterCandidate.matches("  JOSE  nu", rows: [], book: book).map(\.name) == ["José Núñez"])
    }

    @Test("people already ticked are not offered again; a listed but unticked person is")
    func pickSkipsTicked() throws {
        let book = try Self.bigBook()
        let rows = [RosterCandidate(personaID: "me", name: "Me", role: nil, source: .me, isTicked: true),
                    RosterCandidate(personaID: Self.sam, name: "Sam Lee", role: nil, source: .saved, isTicked: true),
                    RosterCandidate(personaID: nil, name: "Ana Ortiz", role: nil, source: .calendar, isTicked: true),
                    RosterCandidate(personaID: Self.priya, name: "Priya Raman", role: nil, source: .saved,
                                    isTicked: false)]
        #expect(RosterCandidate.matches("", rows: rows, book: book).map(\.name) == ["Priya Raman", "Samira Khan"])
    }

    @Test("with nothing typed, everyone not yet ticked is offered by name; the limit caps a long list")
    func pickEmptyAndLimit() throws {
        let book = try Self.bigBook()
        #expect(RosterCandidate.matches(" ", rows: [], book: book).map(\.name)
            == ["Ana Ortiz", "Me", "Priya Raman", "Sam Lee", "Samira Khan"])
        #expect(RosterCandidate.matches("a", rows: [], book: book, limit: 2).map(\.name) == ["Ana Ortiz", "Priya Raman"])
    }

    @Test("guard: text no saved person matches offers nothing, and a limit below one offers nothing")
    func pickGuards() throws {
        let book = try Self.bigBook()
        #expect(RosterCandidate.matches("zzz", rows: [], book: book).isEmpty)
        #expect(RosterCandidate.matches("sam", rows: [], book: book, limit: 0).isEmpty)
    }

    @Test("determinism: people with the same rank come back in the same order whatever the book's order")
    func pickDeterminism() throws {
        let book = try Self.bigBook()
        let shuffled = PersonaBook(personas: book.personas.reversed())
        #expect(RosterCandidate.matches("a", rows: [], book: book) == RosterCandidate.matches("a", rows: [], book: shuffled))
    }

    @Test("picking an offered person adds them ticked, with their id and role")
    func pickMatch() throws {
        let book = try Self.bigBook()
        let pick = try #require(RosterCandidate.matches("samira", rows: Self.rows(), book: book).first)
        let rows = RosterCandidate.adding(pick.name, to: Self.rows(), book: book)
        #expect(rows.last == RosterCandidate(personaID: "p-00000004", name: "Samira Khan", role: "student",
                                             source: .typed, isTicked: true))
    }

    @Test("the answer is the ticked rows: a person by id, a name with no person as a new name")
    func choices() {
        var rows = Self.rows()
        rows.append(RosterCandidate(personaID: Self.sam, name: "Sam", role: nil, source: .saved, isTicked: false))
        rows[1].isTicked = true
        #expect(RosterCandidate.choices(rows) == [.person("me"), .newName("Ana Ortiz")])
    }

    // MARK: Matching voices to the people present

    /// Priya sounds like [1, 0, 0], Sam like [0, 1, 0]; Me has no samples.
    static func turns(_ vectors: [[Float]], track: Speaker = .others) -> MeetingVoices {
        VoiceFixtures.voices(vectors.enumerated().map { i, v in
            VoiceFixtures.turn(Double(i * 10), Double(i * 10 + 10), i, v)
        }, track: track)
    }

    @Test("each voice goes to the closest person present, and no person takes two voices")
    func oneToOne() throws {
        let book = try VoiceFixtures.book()
        // Both voices are closest to Priya; the closer one keeps her, and the
        // other is left unnamed rather than given her too.
        let voices = Self.turns([[1, 0.2, 0], [1, 0.1, 0]])
        let m = RosterMatcher.match(voices: voices, track: .others, present: ["me", Self.priya], book: book)
        #expect(m == [VoiceKey(track: .others, cluster: 1): Self.priya])
        // With Sam present too, the voice left over is his: one voice, one person left.
        let both = RosterMatcher.match(voices: voices, track: .others, present: ["me", Self.priya, Self.sam], book: book)
        #expect(both == [VoiceKey(track: .others, cluster: 1): Self.priya, VoiceKey(track: .others, cluster: 0): Self.sam])
    }

    @Test("only people present are candidates, however close someone absent sounds")
    func onlyPresent() throws {
        let book = try VoiceFixtures.book()
        let m = RosterMatcher.match(voices: Self.turns([[0, 1, 0]]), track: .others, present: [Self.priya], book: book)
        // Sam is absent; Priya does not sound like this voice; but she is the
        // only one left for the only voice, so she takes it.
        #expect(m == [VoiceKey(track: .others, cluster: 0): Self.priya])
        let two = RosterMatcher.match(voices: Self.turns([[0, 1, 0], [0, 0, 1]]), track: .others,
                                      present: ["me", Self.priya], book: book)
        #expect(two.isEmpty)
    }

    @Test("the one voice left goes to the one person left; the user is never on a call's Others track")
    func lastOneLeft() throws {
        let book = try VoiceFixtures.book()
        var b = book
        try b.add(name: "Ana Ortiz", now: Self.t0, id: "p-00000003")
        let voices = Self.turns([[1, 0, 0], [0, 0, 1]])
        let m = RosterMatcher.match(voices: voices, track: .others, present: ["me", Self.priya, "p-00000003"], book: b)
        #expect(m == [VoiceKey(track: .others, cluster: 0): Self.priya, VoiceKey(track: .others, cluster: 1): "p-00000003"])
        // In the room the user is a candidate too, so two are left for one voice: no guess.
        let room = Self.turns([[1, 0, 0], [0, 0, 1]], track: .room)
        let r = RosterMatcher.match(voices: room, track: .room, present: ["me", Self.priya, "p-00000003"], book: b)
        #expect(r == [VoiceKey(track: .room, cluster: 0): Self.priya])
    }

    @Test("guard: no voices, no list, or a voice on another track gives no match")
    func matchGuards() throws {
        let book = try VoiceFixtures.book()
        #expect(RosterMatcher.match(voices: nil, track: .others, present: [Self.priya], book: book).isEmpty)
        #expect(RosterMatcher.match(voices: Self.turns([[1, 0, 0]]), track: .others, present: nil, book: book).isEmpty)
        #expect(RosterMatcher.match(voices: Self.turns([[1, 0, 0]], track: .room), track: .others,
                                    present: [Self.priya], book: book).isEmpty)
    }

    @Test("guard: a voice as close to two people present goes to neither")
    func tieNoMatch() throws {
        let book = try VoiceFixtures.book()
        let m = RosterMatcher.match(voices: Self.turns([[1, 1, 0], [0, 0, 1], [0, 0.1, 1]]), track: .others,
                                    present: [Self.priya, Self.sam], book: book)
        #expect(m.isEmpty)
    }

    @Test("determinism: the same voices and people give the same matches")
    func matchDeterministic() throws {
        let book = try VoiceFixtures.book()
        let v = Self.turns([[1, 0.2, 0], [0.1, 1, 0], [1, 0.1, 0]])
        let a = RosterMatcher.match(voices: v, track: .others, present: [Self.sam, Self.priya], book: book)
        let b = RosterMatcher.match(voices: v, track: .others, present: [Self.priya, Self.sam], book: book)
        #expect(a == b && a.count == 2)
    }

    // MARK: Where the speaker changes

    @Test("a change of voice is placed in the gap between two turns; the same voice continuing is no change")
    func boundaries() {
        let turns = [VoiceFixtures.turn(0, 4, 0), VoiceFixtures.turn(5, 9, 0), VoiceFixtures.turn(10, 12, 1),
                     VoiceFixtures.turn(11, 15, 0)]
        #expect(VoiceBoundaries.times(in: turns) == [9.5, 11])
        #expect(VoiceBoundaries.times(in: []) == [])
        // Given out of order, the same answer.
        #expect(VoiceBoundaries.times(in: turns.reversed()) == [9.5, 11])
    }
}
