import Foundation
import Testing
@testable import MatuCore

/// Unit, guard and determinism tests for fixing a speaker in place: which
/// lines a click on a speaker label covers, which lines share its voice, and
/// the order of the names offered.
@Suite("Speaker fix in the transcript")
struct SpeakerFixTests {
    static func seg(_ s: Double, _ sp: Speaker = .others) -> TranscriptSegment {
        TranscriptSegment(start: s, end: s + 1, speaker: sp, text: "x")
    }

    // MARK: The run under a label

    @Test("a label covers its own line and the unlabelled lines after it, through marks")
    func run() {
        let lines: [ScreenplayLine] = [
            .speech(index: 0, time: 0, speaker: "OTHERS", text: "a", isMe: false),
            .speech(index: 1, time: 1, speaker: nil, text: "b", isMe: false),
            .marker(time: 2, label: "Mark"),
            .speech(index: 2, time: 3, speaker: nil, text: "c", isMe: false),
            .speech(index: 3, time: 4, speaker: "ME", text: "d", isMe: true),
            .speech(index: 4, time: 5, speaker: nil, text: "e", isMe: true),
        ]
        #expect(SpeakerFix.run(startingAt: 0, in: lines) == [0, 1, 2])
        #expect(SpeakerFix.run(startingAt: 3, in: lines) == [3, 4])
    }

    @Test("guard: an index with no labelled line gives no lines")
    func runGuard() {
        let lines: [ScreenplayLine] = [.speech(index: 0, time: 0, speaker: nil, text: "a", isMe: false)]
        #expect(SpeakerFix.run(startingAt: 0, in: lines).isEmpty)
        #expect(SpeakerFix.run(startingAt: 7, in: lines).isEmpty)
    }

    // MARK: Lines in the same voice

    @Test("with voices, the same voice is the same cluster on the same track")
    func sameVoiceByCluster() {
        let t = [Self.seg(0), Self.seg(2), Self.seg(4), Self.seg(6, .me)]
        let voices = VoiceFixtures.voices([VoiceFixtures.turn(0, 1, 0), VoiceFixtures.turn(2, 3, 1),
                                           VoiceFixtures.turn(4, 5, 0)])
        let lv = LineVoices(transcript: t, voices: voices)
        let names = ["Others", "Others", "Others", "Me"]
        #expect(SpeakerFix.sameVoice(as: 0, transcript: t, voices: lv, names: names) == [0, 2])
        #expect(SpeakerFix.sameVoice(as: 1, transcript: t, voices: lv, names: names) == [1])
    }

    @Test("without voices, the same voice is the same track shown under the same name")
    func sameVoiceByName() {
        let t = [Self.seg(0), Self.seg(2), Self.seg(4), Self.seg(6, .me)]
        let lv = LineVoices(transcript: t, voices: nil)
        let names = ["Others", "Priya Raman", "Others", "Others"]
        #expect(SpeakerFix.sameVoice(as: 0, transcript: t, voices: lv, names: names) == [0, 2])
    }

    @Test("guard: an index outside the transcript gives no lines")
    func sameVoiceGuard() {
        let t = [Self.seg(0)]
        #expect(SpeakerFix.sameVoice(as: 3, transcript: t, voices: LineVoices(transcript: t, voices: nil),
                                     names: ["Others"]).isEmpty)
    }

    // MARK: Names to offer

    @Test("the people present come first in their order, then everyone else by name")
    func choices() throws {
        var b = try PersonaFixtures.book()
        try b.add(name: "Ana Ortiz", now: PersonaFixtures.t0, id: "p-00000003")
        let c = SpeakerFix.choices(present: ["p-00000002", "me"], book: b)
        #expect(c.present.map(\.id) == ["p-00000002", "me"])
        #expect(c.others.map(\.name) == ["Ana Ortiz", "Priya Raman"])
    }

    @Test("guard: a present id missing from the book is skipped, and nobody is offered twice")
    func choicesGuard() throws {
        let b = try PersonaFixtures.book()
        let c = SpeakerFix.choices(present: ["gone", "me", "me"], book: b)
        #expect(c.present.map(\.id) == ["me"])
        #expect(Set(c.present.map(\.id)).isDisjoint(with: c.others.map(\.id)))
    }

    @Test("determinism: the same input gives the same choices")
    func determinism() throws {
        let b = try PersonaFixtures.book()
        let first = SpeakerFix.choices(present: ["p-00000001"], book: b)
        for _ in 0..<5 { #expect(SpeakerFix.choices(present: ["p-00000001"], book: b) == first) }
    }

    @Test("functional: fixing a run through SpeakerAssignments names exactly those lines")
    func functional() throws {
        let t = [Self.seg(0), Self.seg(2), Self.seg(4)]
        let rows = t.enumerated().map { TranscriptRow.segment(index: $0.offset, segment: $0.element, speakerName: "Others") }
        let lines = Screenplay.lines(rows)
        let run = SpeakerFix.run(startingAt: 0, in: lines)
        var a = SpeakerAssignments()
        try a.assign(lines: run, to: "p-00000002", in: t)
        #expect(run.map { a.personaID(forLine: $0) } == Array(repeating: "p-00000002", count: run.count))
    }
}

/// The "Who was here?" text and buttons, by whether voices can be told apart.
@Suite("Who was here? wording")
struct RosterPromptTests {
    @Test("voices on: the window promises to listen for that many voices")
    func on() {
        let v = VoiceRecognition.of(enabled: true, installed: true)
        #expect(v == .on)
        #expect(RosterPrompt.explanation(v).contains("listens for that many voices"))
        #expect(RosterPrompt.setupTitle(v) == nil)
    }

    @Test("guard: voices off or not downloaded never promise voice matching, and offer to set it up")
    func off() {
        #expect(VoiceRecognition.of(enabled: false, installed: true) == .off)
        #expect(VoiceRecognition.of(enabled: true, installed: false) == .notDownloaded)
        #expect(VoiceRecognition.of(enabled: false, installed: false) == .notDownloaded)
        for v in [VoiceRecognition.off, .notDownloaded] {
            #expect(!RosterPrompt.explanation(v).contains("listens for"))
            #expect(RosterPrompt.explanation(v).contains("not told apart"))
        }
        #expect(RosterPrompt.setupTitle(.off) == "Turn on Recognise voices")
        #expect(RosterPrompt.setupTitle(.notDownloaded) == "Set up voice recognition (22 MB)")
    }

    @Test("after recording there is one Confirm; from the library Save is primary and reprocessing is separate")
    func buttons() {
        #expect(RosterPrompt.buttons(afterRecording: true) == .init(primary: "Confirm", reprocess: nil))
        let b = RosterPrompt.buttons(afterRecording: false)
        #expect(b.primary == "Save")
        #expect(b.reprocess == "Save and process again")
    }
}

/// Type-ahead in "Who was here?": someone already listed is offered as a
/// tick, never as a second row.
@Suite("Who was here? type-ahead")
struct RosterTypeAheadTests {
    @Test("a listed, ticked person shows as ticked; a listed, unticked one as listed; others as new")
    func states() throws {
        var b = try PersonaFixtures.book()
        try b.add(name: "Samira Khan", now: PersonaFixtures.t0, id: "p-00000003")
        let rows = [
            RosterCandidate(personaID: "p-00000002", name: "Sam Lee", role: nil, source: .saved, isTicked: true),
            RosterCandidate(personaID: "p-00000001", name: "Priya Raman", role: nil, source: .calendar, isTicked: false),
        ]
        let sam = RosterCandidate.typeAhead("sam", rows: rows, book: b)
        #expect(sam.map(\.persona.name) == ["Sam Lee", "Samira Khan"])
        #expect(sam.map(\.state) == [.ticked, .new])
        #expect(RosterCandidate.typeAhead("pri", rows: rows, book: b).map(\.state) == [.listed])
    }

    @Test("guard: nothing typed offers nothing, and the limit holds")
    func guards() throws {
        let b = try PersonaFixtures.book()
        #expect(RosterCandidate.typeAhead("  ", rows: [], book: b).isEmpty)
        #expect(RosterCandidate.typeAhead("a", rows: [], book: b, limit: 1).count == 1)
        #expect(RosterCandidate.typeAhead("a", rows: [], book: b, limit: 0).isEmpty)
    }
}

/// The one quiet line under a meeting's title.
@Suite("Meeting page header line")
struct MeetingPageLineTests {
    @Test("date, length, kind and template only: people and the model are not repeated")
    func line() {
        let m = P.meeting(at: P.date(2026, 11, 30, 14), attendees: ["Sam"], eventID: "e1", model: "gemma")
        #expect(MeetingHeaderText.pageLine(m, templateName: "General", timeZone: P.utc)
            == "30 Nov 2026, 14:00 · 48 min · Online call · General")
    }

    @Test("guard: still recording has no length, and a blank template is left out")
    func guards() {
        let m = P.meeting(at: P.date(2026, 11, 30, 14), duration: 0, mode: .inPerson, status: .recording)
        #expect(MeetingHeaderText.pageLine(m, templateName: " ", timeZone: P.utc) == "30 Nov 2026, 14:00 · In person")
    }
}

/// The steps on the meeting page while it is processed.
@Suite("Meeting page processing steps")
struct PageStepsTests {
    @Test("summarising: transcript and voices done, summary working")
    func summarising() {
        let s = ProcessingSteps.pageSteps(status: .summarizing, hasTranscript: true, findsVoices: true)
        #expect(s.map(\.title) == ["Transcribe", "Find voices", "Summarise"])
        #expect(s.map(\.state) == [.done, .done, .active])
    }

    @Test("guard: voices off has no voice step, and a failed transcription leaves the summary pending")
    func guards() {
        let s = ProcessingSteps.pageSteps(status: .failed, hasTranscript: false, findsVoices: false)
        #expect(s.map(\.title) == ["Transcribe", "Summarise"])
        #expect(s.map(\.state) == [.failed, .pending])
    }
}

/// The owner chip on an action item: solid when the owner is someone ticked
/// as present, dashed when the summary named someone Matu cannot confirm.
@Suite("Action item owner chip")
struct OwnerChipTests {
    @Test("an owner who was present is confirmed, matched without case or extra spaces")
    func confirmed() {
        #expect(ActionItemOwner.isConfirmed("  sam lee ", present: ["Sam Lee", "Priya Raman"]))
    }

    @Test("guard: an owner nobody ticked, or a blank owner, is not confirmed")
    func guards() {
        #expect(!ActionItemOwner.isConfirmed("Ana", present: ["Sam Lee"]))
        #expect(!ActionItemOwner.isConfirmed("  ", present: ["  "]))
        #expect(!ActionItemOwner.isConfirmed("Sam", present: []))
    }
}

/// What People shows about a person's voice and meetings.
@Suite("People voice card")
struct PersonVoiceCardTests {
    static func sample(_ m: String) -> VoiceSample {
        VoiceSample(meetingID: m, segmentIndex: 0, embedding: VoiceEmbedding(model: "fake@1", vector: [1, 0]))
    }

    static func meeting(_ id: String, day: Int, present: [String]?) -> Meeting {
        var m = P.meeting(id, at: P.date(2026, 12, day, 10))
        m.present = present
        return m
    }

    @Test("samples are counted, the newest meeting with a sample is last heard, and meetings attended are newest first")
    func card() {
        let p = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0,
                        voiceSamples: [Self.sample("a"), Self.sample("c"), Self.sample("c")])
        let ms = [Self.meeting("a", day: 1, present: ["p-1"]), Self.meeting("b", day: 2, present: ["me"]),
                  Self.meeting("c", day: 3, present: ["p-1", "me"])]
        let card = PersonVoiceCard.of(p, meetings: ms)
        #expect(card.samples == 3)
        #expect(card.lastHeard?.id == "c")
        #expect(card.attended.map(\.id) == ["c", "a"])
    }

    @Test("guard: no samples is not learnt, and a sample from a deleted meeting is not last heard")
    func guards() {
        let none = PersonVoiceCard.of(Persona(id: "p-2", name: "Sam", createdAt: PersonaFixtures.t0), meetings: [])
        #expect(none.samples == 0 && none.lastHeard == nil && none.attended.isEmpty)
        let gone = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0, voiceSamples: [Self.sample("gone")])
        #expect(PersonVoiceCard.of(gone, meetings: [Self.meeting("a", day: 1, present: nil)]).lastHeard == nil)
    }

    @Test("Settings' Voices learnt line: who has samples, then who has none, in book order")
    func learntSummary() {
        func p(_ id: String, _ name: String, _ n: Int) -> Persona {
            Persona(id: id, name: name, createdAt: PersonaFixtures.t0,
                    voiceSamples: (0..<n).map { _ in Self.sample("m-\(id)") })
        }
        let priya = p("priya", "Priya Raman", 4), sam = p("sam", "Sam Lee", 0)
        #expect(PersonVoiceCard.learntSummary([priya, sam]) == "Priya Raman: 4 samples · Sam Lee: not learnt yet")
        #expect(PersonVoiceCard.learntSummary([sam, p("a", "Ana", 1), p("b", "Bo", 0)])
                == "Ana: 1 sample · 2 people not learnt yet")
        #expect(PersonVoiceCard.learntSummary([priya]) == "Priya Raman: 4 samples")
        // Guard: an empty book says so rather than showing an empty line.
        #expect(PersonVoiceCard.learntSummary([]) == "Nobody in People yet")
        // Deterministic: the same book gives the same line.
        #expect(PersonVoiceCard.learntSummary([priya, sam]) == PersonVoiceCard.learntSummary([priya, sam]))
    }

    @Test("The list line under a name: the role, then whether the voice is learnt, as the design words it")
    func listSubtitle() {
        let t0 = PersonaFixtures.t0
        let me = Persona(id: Persona.meID, name: "Me", createdAt: t0)
        #expect(PersonVoiceCard.listSubtitle(me) == "You")
        var meLearnt = me
        meLearnt.voiceSamples = [Self.sample("a")]
        #expect(PersonVoiceCard.listSubtitle(meLearnt) == "You · voice learnt")
        let priya = Persona(id: "p-1", name: "Priya", role: "Advisor", createdAt: t0, voiceSamples: [Self.sample("a")])
        #expect(PersonVoiceCard.listSubtitle(priya) == "Advisor · voice learnt")
        let samira = Persona(id: "p-3", name: "Samira", role: "Student", createdAt: t0)
        #expect(PersonVoiceCard.listSubtitle(samira) == "Student")
        let sam = Persona(id: "p-2", name: "Sam", createdAt: t0)
        #expect(PersonVoiceCard.listSubtitle(sam) == "Not learnt yet")
    }

    @Test("Last heard names the weekday, day and month, then the meeting")
    func lastHeardLine() {
        let m = P.meeting("a", title: "Weekly research sync", at: P.date(2026, 12, 9, 15))
        let p = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0, voiceSamples: [Self.sample("a")])
        let card = PersonVoiceCard.of(p, meetings: [m])
        #expect(card.lastHeardLine(timeZone: P.utc) == "Last heard Wed 9 Dec, in Weekly research sync")
        let none = PersonVoiceCard.of(Persona(id: "p-2", name: "Sam", createdAt: PersonaFixtures.t0), meetings: [m])
        #expect(none.lastHeardLine(timeZone: P.utc) == nil)
    }

    @Test("determinism: meetings on the same day are ordered by id")
    func determinism() {
        let p = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0)
        let ms = [Self.meeting("b", day: 1, present: ["p-1"]), Self.meeting("a", day: 1, present: ["p-1"])]
        #expect(PersonVoiceCard.of(p, meetings: ms).attended.map(\.id) == ["b", "a"])
        #expect(PersonVoiceCard.of(p, meetings: ms.reversed()).attended.map(\.id) == ["b", "a"])
    }
}

@Suite("Voice clip: the sample People plays")
struct VoiceClipTests {
    static func sample(_ m: String, _ i: Int) -> VoiceSample {
        VoiceSample(meetingID: m, segmentIndex: i, embedding: VoiceEmbedding(model: "fake@1", vector: [1, 0]))
    }

    static func seg(_ start: Double, _ end: Double, _ s: Speaker = .others) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, speaker: s, text: "x")
    }

    static let ms = [PersonVoiceCardTests.meeting("old", day: 1, present: nil),
                     PersonVoiceCardTests.meeting("new", day: 3, present: nil)]

    @Test("the newest meeting with audio wins, and its longest sampled line is played on that line's track")
    func picksNewestLongest() {
        let p = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0,
                        voiceSamples: [Self.sample("old", 0), Self.sample("new", 0), Self.sample("new", 1)])
        let t = ["old": [Self.seg(0, 20)], "new": [Self.seg(10, 12), Self.seg(30, 35)]]
        let clip = VoiceClip.pick(p, meetings: Self.ms, transcript: { t[$0] }, hasAudio: { _ in true })
        #expect(clip == VoiceClip(meetingID: "new", start: 30, end: 35, track: .others))
    }

    @Test("a long line is cut to the clip length, and a room line plays both tracks")
    func capsLength() {
        let p = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0, voiceSamples: [Self.sample("new", 0)])
        let clip = VoiceClip.pick(p, meetings: Self.ms, transcript: { _ in [Self.seg(5, 60, .room)] },
                                  hasAudio: { _ in true })
        #expect(clip == VoiceClip(meetingID: "new", start: 5, end: 5 + VoiceClip.maxLength, track: .both))
    }

    @Test("guard: a meeting without audio is skipped for an older one that has it")
    func skipsNoAudio() {
        let p = Persona(id: "p-1", name: "Priya", createdAt: PersonaFixtures.t0,
                        voiceSamples: [Self.sample("old", 0), Self.sample("new", 0)])
        let clip = VoiceClip.pick(p, meetings: Self.ms, transcript: { _ in [Self.seg(1, 3)] },
                                  hasAudio: { $0 == "old" })
        #expect(clip?.meetingID == "old")
    }

    @Test("guard: no clip for no samples, a deleted meeting, a missing transcript, a stale index or an empty line")
    func guards() {
        let none = Persona(id: "p-2", name: "Sam", createdAt: PersonaFixtures.t0)
        #expect(VoiceClip.pick(none, meetings: Self.ms, transcript: { _ in [Self.seg(0, 1)] }, hasAudio: { _ in true }) == nil)
        let gone = Persona(id: "p-1", name: "P", createdAt: PersonaFixtures.t0, voiceSamples: [Self.sample("gone", 0)])
        #expect(VoiceClip.pick(gone, meetings: Self.ms, transcript: { _ in [Self.seg(0, 1)] }, hasAudio: { _ in true }) == nil)
        let p = Persona(id: "p-1", name: "P", createdAt: PersonaFixtures.t0, voiceSamples: [Self.sample("new", 4)])
        #expect(VoiceClip.pick(p, meetings: Self.ms, transcript: { _ in nil }, hasAudio: { _ in true }) == nil)
        #expect(VoiceClip.pick(p, meetings: Self.ms, transcript: { _ in [Self.seg(0, 1)] }, hasAudio: { _ in true }) == nil)
        let empty = Persona(id: "p-1", name: "P", createdAt: PersonaFixtures.t0, voiceSamples: [Self.sample("new", 0)])
        #expect(VoiceClip.pick(empty, meetings: Self.ms, transcript: { _ in [Self.seg(4, 4)] }, hasAudio: { _ in true }) == nil)
    }

    @Test("determinism: input order does not change the clip, and equal lengths pick the earlier line")
    func determinism() {
        let p = Persona(id: "p-1", name: "P", createdAt: PersonaFixtures.t0,
                        voiceSamples: [Self.sample("new", 1), Self.sample("new", 0)])
        let t: (String) -> [TranscriptSegment]? = { _ in [Self.seg(0, 2), Self.seg(5, 7)] }
        let a = VoiceClip.pick(p, meetings: Self.ms, transcript: t, hasAudio: { _ in true })
        let b = VoiceClip.pick(p, meetings: Self.ms.reversed(), transcript: t, hasAudio: { _ in true })
        #expect(a == b && a?.start == 0)
    }
}
