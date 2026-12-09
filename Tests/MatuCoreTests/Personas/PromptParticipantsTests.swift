import Foundation
import Testing
@testable import MatuCore

@Suite("Prompt participants")
struct PromptParticipantsTests {
    let template = SummaryTemplate(id: "t", name: "Test", sections: ["Decisions", "Action items"])
    let t = PersonaFixtures.transcript
    let notes = [NoteLine(text: "ablation", time: 11)]

    func attribution(meName: String = "Me") throws -> SpeakerAttribution {
        var book = try PersonaFixtures.book()
        if meName != "Me" { try book.update("me", name: meName, role: nil, notes: nil, now: PersonaFixtures.t0) }
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        try a.assign(lines: [3], to: "p-00000002", in: t)
        return SpeakerAttribution(transcript: t, assignments: a, book: book, baseNames: [:])
    }

    static func reply(owner: String?) -> String {
        let o = owner.map { "\"\($0)\"" } ?? "null"
        return #"{"overview": "Short.", "topics": [], "sections": [{"title": "Decisions", "items": []},"#
            + #" {"title": "Action items", "items": [{"text": "Run the ablation", "time": "00:15", "owner": \#(o)}]}],"#
            + #" "filled_notes": [{"index": 0, "detail": "Sam will run it."}]}"#
    }

    @Test func withoutSpeakersThePromptIsUnchanged() {
        let old = PromptBuilder.summaryMessages(template: template, notes: notes, segments: t, duration: 20)
        let new = PromptBuilder.summaryMessages(template: template, notes: notes, segments: t, duration: 20, speakers: nil)
        #expect(old == new)
        #expect(!old[1].content.contains("Participants"))
    }

    @Test func participantsBlockAndNamedLines() throws {
        let speakers = try #require(PromptSpeakers(try attribution(meName: "Kaus")))
        let m = PromptBuilder.summaryMessages(template: template, notes: notes, segments: t, duration: 20, speakers: speakers)
        #expect(m[1].content.contains("""
            Participants:
            - Priya Raman (advisor)
            - Kaus (the user)
            - Sam Lee

            Transcript:
            [00:00] Priya Raman: Hi, shall we start?
            [00:05] Kaus: Sure. Baselines are done.
            [00:10] Priya Raman: Sam, can you add the ablation?
            [00:15] Sam Lee: Yes, I will run it tonight.
            """))
        #expect(m[0].content.contains(#""owner": for action items, the person responsible, if it was said; otherwise null. "Kaus" is the user. Use names exactly as they appear under Participants"#))
        #expect(!m[0].content.contains(#""Me" is the user"#))
    }

    @Test func unidentifiedTrackIsListedAsNotIdentified() throws {
        var a = SpeakerAssignments()
        try a.assign(lines: [0], to: "p-00000001", in: t)
        let attr = SpeakerAttribution(transcript: t, assignments: a, book: try PersonaFixtures.book(), baseNames: [:])
        let speakers = try #require(PromptSpeakers(attr))
        #expect(speakers.participantsBlock == "- Priya Raman (advisor)\n- Me (the user)\n- Others (not identified)")
    }

    @Test func trivialAttributionGivesNoSpeakers() {
        let attr = SpeakerAttribution(transcript: t, assignments: nil, book: PersonaBook(), baseNames: [:])
        #expect(PromptSpeakers(attr) == nil)
    }

    @Test func mapAndReduceCarryParticipants() throws {
        let speakers = try #require(PromptSpeakers(try attribution()))
        let map = PromptBuilder.mapMessages(template: template, notes: notes, chunk: Array(t[2...3]),
                                            names: Array(speakers.names[2...3]), part: 2, of: 2, speakers: speakers)
        #expect(map[1].content.contains("[00:15] Sam Lee: Yes, I will run it tonight."))
        #expect(map[1].content.contains("Participants:\n- Priya Raman (advisor)"))
        let reduce = PromptBuilder.reduceMessages(template: template, notes: notes, partials: ["- [00:15] x"],
                                                  duration: 20, speakers: speakers)
        #expect(reduce[1].content.contains("Participants:\n- Priya Raman (advisor)\n- Me (the user)\n- Sam Lee"))
        #expect(reduce[0].content.contains("Use names exactly as they appear under Participants"))
    }

    @Test func chunkerRefactorKeepsChunks() {
        let long = (0..<40).map { TranscriptSegment(start: Double($0), end: Double($0) + 1, speaker: $0 % 2 == 0 ? .me : .others,
                                                    text: String(repeating: "word ", count: 20)) }
        let chunks = TranscriptChunker.chunks(long, maxTokens: 120, overlapSegments: 2)
        let ranges = TranscriptChunker.chunkRanges(costs: long.map(TranscriptChunker.estimatedTokens), maxTokens: 120,
                                                   overlapSegments: 2)
        #expect(chunks == ranges.map { Array(long[$0]) })
        #expect(chunks.count > 1)
    }

    // MARK: Owner resolution

    @Test(arguments: [
        ("Sam Lee", "p-00000002"), ("sam lee", "p-00000002"), ("Sam", "p-00000002"),
        ("Priya", "p-00000001"), ("Me", "me"), ("Kaus", "me"), ("Alex", nil), ("", nil),
    ] as [(String, String?)])
    func ownersResolveToParticipants(owner: String, expected: String?) throws {
        let speakers = try #require(PromptSpeakers(try attribution(meName: "Kaus")))
        #expect(OwnerResolver.personaID(for: owner, among: speakers.participants, meName: "Kaus") == expected)
    }

    @Test func ambiguousFirstNameDoesNotResolve() {
        let people = [Participant(name: "Sam Lee", role: nil, personaID: "p-1"),
                      Participant(name: "Sam Ortiz", role: nil, personaID: "p-2")]
        #expect(OwnerResolver.personaID(for: "Sam", among: people, meName: "Me") == nil)
        #expect(OwnerResolver.personaID(for: "Sam Ortiz", among: people, meName: "Me") == "p-2")
    }

    // MARK: Summariser

    @Test func summariserSendsParticipantsAndResolvesOwners() async throws {
        let chat = ScriptedSummaryChat([.text(Self.reply(owner: "Sam Lee"))])
        let s = try await Summarizer(chat: chat, model: "m").summarize(
            segments: t, notes: notes, template: template, duration: 20, contextTokens: 8000,
            attribution: try attribution())
        let req = try #require(chat.requests.first)
        #expect(req.messages[1].content.contains("[00:15] Sam Lee: Yes, I will run it tonight."))
        #expect(s.sections[1].items == [SummaryItem(text: "Run the ablation", time: 15, owner: "Sam Lee",
                                                    ownerPersonaID: "p-00000002")])
    }

    @Test func summariserMapReduceUsesNames() async throws {
        let long = (0..<60).map { i in
            TranscriptSegment(start: Double(i), end: Double(i) + 1, speaker: i % 2 == 0 ? .me : .others,
                              text: "Sentence number \(i) about the experiments and the seeds we ran.")
        }
        var a = SpeakerAssignments()
        a.assignTrack(.others, to: "p-00000001")
        let attr = SpeakerAttribution(transcript: long, assignments: a, book: try PersonaFixtures.book(), baseNames: [:])
        let chat = ScriptedSummaryChat(Array(repeating: .text("- [00:01] note"), count: 10) + [.text(Self.reply(owner: "Priya"))])
        // Script enough map replies; the reduce reply is the last one actually used.
        let s = try await Summarizer(chat: FirstJSONChat(inner: chat), model: "m").summarize(
            segments: long, notes: notes, template: template, duration: 60, contextTokens: 2600, attribution: attr)
        let maps = chat.requests.filter { $0.messages[0].content.contains("taking notes on part") }
        #expect(maps.count > 1)
        #expect(maps.allSatisfy { $0.messages[1].content.contains("Priya Raman:") })
        #expect(!maps.contains { $0.messages[1].content.contains("Others:") })
        #expect(s.sections[1].items.first?.ownerPersonaID == "p-00000001")
    }

    @Test func determinismSameInputsSameRequests() async throws {
        let c1 = ScriptedSummaryChat([.text(Self.reply(owner: nil))])
        let c2 = ScriptedSummaryChat([.text(Self.reply(owner: nil))])
        for c in [c1, c2] {
            _ = try await Summarizer(chat: c, model: "m").summarize(
                segments: t, notes: notes, template: template, duration: 20, contextTokens: 8000,
                attribution: try attribution())
        }
        #expect(c1.requests == c2.requests)
    }

    @Test func currentNamesRewriteOwnersAfterRename() throws {
        var book = try PersonaFixtures.book()
        let summary = Summary(templateID: "t", overview: "o", sections: [
            SummarySection(title: "Action items", items: [
                SummaryItem(text: "a", time: nil, owner: "Sam Lee", ownerPersonaID: "p-00000002"),
                SummaryItem(text: "b", time: nil, owner: "Advisor"),
            ]),
        ], filledNotes: [], model: "m")
        try book.update("p-00000002", name: "Samuel Lee", role: nil, notes: nil, now: PersonaFixtures.t0)
        let renamed = summary.withCurrentPersonaNames(book)
        #expect(renamed.sections[0].items.map(\.owner) == ["Samuel Lee", "Advisor"])
        try book.remove("p-00000002")
        #expect(summary.withCurrentPersonaNames(book).sections[0].items[0].owner == "Sam Lee")
    }

    @Test func ownerPersonaIDIsOmittedFromJSONWhenNil() throws {
        let data = try StoreCoding.encoder().encode(SummaryItem(text: "a", time: 1, owner: "Me"))
        #expect(!String(decoding: data, as: UTF8.self).contains("ownerPersonaID"))
    }
}

/// Answers the reduce step with the JSON reply: map calls get notes, the
/// first request whose system prompt asks for JSON gets the JSON.
final class FirstJSONChat: ChatModel, @unchecked Sendable {
    let inner: ScriptedSummaryChat
    init(inner: ScriptedSummaryChat) { self.inner = inner }
    func listModels() async throws -> [String] { [] }
    func complete(_ request: ChatRequest) async throws -> String {
        let answer = try await inner.complete(request)
        if request.messages[0].content.contains("Answer with ONLY one JSON object") {
            return PromptParticipantsTests.reply(owner: "Priya")
        }
        return answer
    }
}
