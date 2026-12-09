import Foundation
import Testing
@testable import MatuCore

/// Tests for the follow-up email prompt.
@Suite("FollowUpDrafter")
struct FollowUpDrafterTests {
    let summary = Summary(
        templateID: "t", overview: "Planned the reruns.",
        sections: [
            SummarySection(title: "Decisions", items: [SummaryItem(text: "Use five seeds", time: 159)]),
            SummarySection(title: "Action items", items: [SummaryItem(text: "Send the method draft", time: 227, owner: "Me")]),
            SummarySection(title: "Open questions", items: []),
        ],
        filledNotes: [FilledNote(note: NoteLine(text: "private thought", time: 10), detail: "secret detail")],
        model: "m1")

    @Test("topic titles are listed after the overview; the email still gets no topic detail")
    func topics() {
        var s = summary
        s.topics = [SummaryTopic(title: "Seed count", time: 100, summary: "Long detail not for the email.",
                                 points: [SummaryPoint(label: "Why", text: "point detail", time: 101)])]
        let user = FollowUpDrafter.messages(summary: s, title: "T", attendees: [])[1].content
        #expect(user.contains("Overview: Planned the reruns.\n\nTopics discussed:\n- Seed count\n\nDecisions:"))
        #expect(!user.contains("Long detail") && !user.contains("point detail"))
    }

    @Test("a system message asks for a short plain-text email; the user message carries the summary")
    func shape() {
        let msgs = FollowUpDrafter.messages(summary: summary, title: "Advisor sync", attendees: ["Dr. Rao", "Priya"])
        #expect(msgs.map(\.role) == [.system, .user])
        let system = msgs[0].content
        #expect(system.contains("plain text"))
        #expect(system.contains("No Markdown"))
        #expect(system.contains("Subject:"))
        #expect(msgs[1].content == """
            Meeting: Advisor sync
            Attendees: Dr. Rao, Priya

            Overview: Planned the reruns.

            Decisions:
            - Use five seeds

            Action items:
            - Send the method draft (owner: Me)

            Open questions:
            - (none)
            """)
    }

    @Test("the user's private notes are not put into the email prompt")
    func notesExcluded() {
        let user = FollowUpDrafter.messages(summary: summary, title: "T", attendees: [])[1].content
        #expect(!user.contains("private thought") && !user.contains("secret detail"))
    }

    @Test("unknown attendees are said to be unknown, so the model writes a general greeting")
    func noAttendees() {
        let msgs = FollowUpDrafter.messages(summary: summary, title: "T", attendees: [])
        #expect(msgs[1].content.contains("Attendees: (not known)"))
    }

    @Test("same input gives identical messages")
    func deterministic() {
        #expect(FollowUpDrafter.messages(summary: summary, title: "T", attendees: ["A"])
            == FollowUpDrafter.messages(summary: summary, title: "T", attendees: ["A"]))
    }
}
