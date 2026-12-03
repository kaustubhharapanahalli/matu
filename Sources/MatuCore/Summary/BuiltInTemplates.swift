import Foundation

/// The summary templates that ship with Matu.
///
/// Each template names the sections a summary must contain, in order, plus
/// guidance for the model and the lower-cased title words that suggest it
/// (used by calendar matching). Section titles are part of the summary
/// contract: the parser rejects output that leaves one out.
public enum BuiltInTemplates {
    /// Any meeting: decisions, action items, open questions, key points.
    public static let general = SummaryTemplate(
        id: "general",
        name: "General",
        sections: ["Decisions", "Action items", "Open questions", "Key points"],
        instructions: "Be concise and factual. Prefer concrete statements over impressions.",
        titleKeywords: ["meeting", "call", "discussion"]
    )

    /// A one-to-one with an advisor or manager.
    public static let oneToOne = SummaryTemplate(
        id: "one-to-one",
        name: "Advisor sync / 1:1",
        sections: ["Progress since last time", "Feedback and advice", "Decisions", "Action items", "Open questions"],
        instructions: "This is a one-to-one between the user (Me) and an advisor or manager. "
            + "Record advice and feedback faithfully, in the advisor's own terms, and who owns each action item.",
        titleKeywords: ["1:1", "1-1", "one-on-one", "sync", "advisor", "check-in", "supervision"]
    )

    /// A short team status meeting.
    public static let standup = SummaryTemplate(
        id: "standup",
        name: "Stand-up",
        sections: ["Done", "Next", "Blockers", "Action items"],
        instructions: "Group updates by person where the transcript makes that clear. Keep each item to one line.",
        titleKeywords: ["standup", "stand-up", "daily", "scrum"]
    )

    /// A job or research interview.
    public static let interview = SummaryTemplate(
        id: "interview",
        name: "Interview",
        sections: ["Background", "Questions asked", "Strengths", "Concerns", "Next steps"],
        instructions: "Report what the candidate said, not a verdict on them. Keep strengths and concerns evidence-based.",
        titleKeywords: ["interview", "screening", "candidate"]
    )

    /// A lecture, seminar or talk.
    public static let lecture = SummaryTemplate(
        id: "lecture",
        name: "Lecture / seminar",
        sections: ["Main topics", "Key concepts", "Examples", "Questions raised", "Follow-up reading"],
        instructions: "Write study notes. Define each key concept in one sentence as the speaker explained it.",
        titleKeywords: ["lecture", "seminar", "talk", "class", "reading group"]
    )

    /// Every built-in template, in the order shown to the user.
    public static let all: [SummaryTemplate] = [general, oneToOne, standup, interview, lecture]
}
