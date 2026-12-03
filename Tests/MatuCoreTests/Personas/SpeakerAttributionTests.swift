import Foundation
import Testing
@testable import MatuCore

@Suite("SpeakerAttribution")
struct SpeakerAttributionTests {
    let t = PersonaFixtures.transcript
    let labels: [Speaker: String] = [.me: "Me", .others: "Others", .room: "Room"]

    func tagged() throws -> SpeakerAssignments {
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        try a.assign(lines: [3], to: "p-00000002", in: t)
        return a
    }

    @Test func untaggedMeetingKeepsTodaysNames() throws {
        let attr = SpeakerAttribution(transcript: t, assignments: nil, book: PersonaBook(), baseNames: labels)
        #expect(attr.names == ["Others", "Me", "Others", "Others"])
        #expect(attr.isTrivial)
        #expect(attr.problems.isEmpty)
        let attendee = SpeakerAttribution(transcript: t, assignments: nil, book: PersonaBook(),
                                          baseNames: [.others: "Advisor"])
        #expect(attendee.names == ["Advisor", "Me", "Advisor", "Advisor"])
    }

    @Test func trackThenLineOverride() throws {
        let attr = SpeakerAttribution(transcript: t, assignments: try tagged(),
                                      book: try PersonaFixtures.book(), baseNames: [.others: "Advisor"])
        #expect(attr.names == ["Priya Raman", "Me", "Priya Raman", "Sam Lee"])
        #expect(attr.personaIDs == ["p-00000001", "me", "p-00000001", "p-00000002"])
        #expect(!attr.isTrivial)
        #expect(attr.participants == [
            Participant(name: "Priya Raman", role: "advisor", personaID: "p-00000001"),
            Participant(name: "Me", role: nil, personaID: "me"),
            Participant(name: "Sam Lee", role: nil, personaID: "p-00000002"),
        ])
    }

    @Test func renamedMeIsUsedUnlessTheTrackWasRenamed() throws {
        var book = try PersonaFixtures.book()
        try book.update("me", name: "Kaus", role: nil, notes: nil, now: PersonaFixtures.t0)
        let attr = SpeakerAttribution(transcript: t, assignments: nil, book: book, baseNames: labels)
        #expect(attr.names[1] == "Kaus")
        #expect(!attr.isTrivial)
        let renamed = SpeakerAttribution(transcript: t, assignments: nil, book: book, baseNames: [.me: "K."])
        #expect(renamed.names[1] == "K.")
    }

    @Test func unidentifiedTracksAreParticipantsWithoutPersona() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [0], to: "p-00000001", in: t)
        let attr = SpeakerAttribution(transcript: t, assignments: a, book: try PersonaFixtures.book(), baseNames: labels)
        #expect(attr.names == ["Priya Raman", "Me", "Others", "Others"])
        #expect(attr.participants.map(\.name) == ["Priya Raman", "Me", "Others"])
        #expect(attr.participants[2].personaID == nil)
    }

    @Test func guardUnknownPersonaIDFallsBackAndIsReported() throws {
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-gone")
        let attr = SpeakerAttribution(transcript: t, assignments: a, book: try PersonaFixtures.book(), baseNames: labels)
        #expect(attr.names == ["Others", "Me", "Others", "Others"])
        #expect(attr.problems == [.unknownPersona(id: "p-gone")])
        #expect(throws: PersonaError.unknownPersona(id: "p-gone")) { try attr.validate() }
    }

    @Test func guardStaleLineTagIsReported() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [3], to: "p-00000002", in: t)
        var moved = t
        moved[3].start = 16
        let attr = SpeakerAttribution(transcript: moved, assignments: a, book: try PersonaFixtures.book(), baseNames: labels)
        #expect(attr.names[3] == "Others")
        #expect(attr.problems == [.lineMoved(index: 3, taggedStart: 15, actualStart: 16)])
        let short = SpeakerAttribution(transcript: Array(t.prefix(2)), assignments: a,
                                       book: try PersonaFixtures.book(), baseNames: labels)
        #expect(short.problems == [.lineOutOfRange(index: 3, count: 2)])
    }

    @Test func transcriptMarkdownUsesPersonaNamesAndSplitsParagraphsByPerson() throws {
        let meeting = StoreFixtures.meeting()
        let md = MeetingTranscript.markdown(meeting: meeting, transcript: t, assignments: try tagged(),
                                            book: try PersonaFixtures.book(), timeZone: TimeZone(identifier: "UTC")!)
        #expect(md.contains("**[00:00] Priya Raman:** Hi, shall we start?\n"))
        #expect(md.contains("**[00:10] Priya Raman:** Sam, can you add the ablation?\n"))
        #expect(md.contains("**[00:15] Sam Lee:** Yes, I will run it tonight.\n"))
        // Same as today for an untagged meeting.
        let plain = MeetingTranscript.markdown(meeting: meeting, transcript: t, assignments: nil,
                                               book: PersonaBook(), timeZone: TimeZone(identifier: "UTC")!)
        var names: [Speaker: String] = [:]
        if let a = meeting.attendees, a.count == 1 { names[.others] = a[0] }
        #expect(plain == TranscriptRenderer.markdown(title: meeting.title, date: meeting.createdAt, segments: t,
                                                     speakerNames: names, timeZone: TimeZone(identifier: "UTC")!))
    }

    @Test func screenplayRowsUseLineNames() throws {
        let attr = SpeakerAttribution(transcript: t, assignments: try tagged(),
                                      book: try PersonaFixtures.book(), baseNames: labels)
        let rows = TranscriptPresentation.rows(segments: t, notes: [], lineNames: attr.names, query: "sam lee")
        #expect(rows.count == 1)
        let lines = Screenplay.lines(TranscriptPresentation.rows(segments: t, notes: [], lineNames: attr.names))
        let shown = lines.map { line -> String? in
            if case let .speech(_, _, speaker, _, _) = line { return speaker }
            return nil
        }
        #expect(shown == ["Priya Raman", "Me", "Priya Raman", "Sam Lee"])
    }

    @Test func determinism() throws {
        let a = SpeakerAttribution(transcript: t, assignments: try tagged(), book: try PersonaFixtures.book(), baseNames: labels)
        let b = SpeakerAttribution(transcript: t, assignments: try tagged(), book: try PersonaFixtures.book(), baseNames: labels)
        #expect(a == b)
    }
}
