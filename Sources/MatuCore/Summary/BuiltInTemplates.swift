import Foundation

/// The summary templates that ship with Matu.
///
/// Each template says what the meeting is and what its notes are for
/// (`about`), what one topic is (`topicGuidance`), which sections the summary
/// must contain, in order, with one line of guidance each (`sectionRules`),
/// and the lower-cased title words that suggest it (used by calendar
/// matching). Section titles are part of the summary contract: the parser
/// rejects output that leaves one out.
///
/// The subjects discussed are written as topics, not as a section, so no
/// template has a "Key points" or "Main topics" section.
public enum BuiltInTemplates {
    /// The guidance shared by every template that has these sections.
    static let decisionsRule = "what was agreed or settled, not what was only proposed."
    static let actionRule = "what someone said they or another person would do. "
        + "Start with the verb, and include the deadline if one was said."
    static let questionsRule = "questions raised and still not answered at the end of the meeting."

    /// Any meeting: decisions, action items, open questions.
    public static let general = SummaryTemplate(
        id: "general",
        name: "General",
        sections: ["Decisions", "Action items", "Open questions"],
        instructions: "Be specific and factual.",
        titleKeywords: ["meeting", "call", "discussion"],
        about: "It is a general meeting. The goal of the notes is to record what was discussed, "
            + "what was decided and who will do what.",
        topicGuidance: "Each subject discussed is one topic.",
        sectionRules: ["Decisions": decisionsRule, "Action items": actionRule, "Open questions": questionsRule]
    )

    /// A one-to-one with an advisor or manager.
    public static let oneToOne = SummaryTemplate(
        id: "one-to-one",
        name: "Advisor sync / 1:1",
        sections: ["Progress since last time", "Feedback and advice", "Decisions", "Action items", "Open questions"],
        instructions: "Record advice faithfully, in the advisor's own terms. Keep advice apart from decisions: "
            + "advice is what the advisor suggested, a decision is what was agreed. Say who owns each action item.",
        titleKeywords: ["1:1", "1-1", "one-on-one", "sync", "advisor", "check-in", "supervision"],
        about: "It is a one-to-one between the user and an advisor or manager. The goal of the notes is to keep "
            + "the advisor's guidance and the agreed next steps, so the user can act on them before the next meeting.",
        topicGuidance: "Each piece of work, problem or piece of advice discussed is one topic.",
        sectionRules: [
            "Progress since last time": "what the user reported as done or changed since the last meeting.",
            "Feedback and advice": "each piece of feedback or advice the advisor gave, in their own terms.",
            "Decisions": decisionsRule, "Action items": actionRule, "Open questions": questionsRule,
        ]
    )

    /// A short team status meeting.
    public static let standup = SummaryTemplate(
        id: "standup",
        name: "Stand-up",
        sections: ["Done", "Next", "Blockers", "Action items"],
        instructions: "Keep each topic summary to one or two sentences and each point to one line.",
        titleKeywords: ["standup", "stand-up", "daily", "scrum"],
        about: "It is a short team status meeting where each person gives an update. The goal of the notes is "
            + "to show each person's progress, plans and blockers at a glance.",
        topicGuidance: "Each person's update is one topic, titled with their name. "
            + "A discussion that broke out is a topic of its own.",
        sectionRules: [
            "Done": "what each person finished, starting with their name.",
            "Next": "what each person plans to do next, starting with their name.",
            "Blockers": "what is stopping someone, and who can unblock it if that was said.",
            "Action items": actionRule,
        ]
    )

    /// A job or research interview.
    public static let interview = SummaryTemplate(
        id: "interview",
        name: "Interview",
        sections: ["Background", "Strengths", "Concerns", "Next steps", "My impressions"],
        instructions: "Report what the candidate said, not a verdict on them. "
            + "Every strength and concern names the answer it comes from.",
        titleKeywords: ["interview", "screening", "candidate"],
        about: "It is a job or research interview. The goal of the notes is to let the interviewer compare "
            + "candidates later on what was actually said.",
        topicGuidance: "Each question or area of questioning is one topic: the question as asked and the answer given.",
        sectionRules: [
            "Background": "the candidate's background as they described it.",
            "Strengths": "each strength the answers showed, with the answer that shows it.",
            "Concerns": "each concern the answers raised, with the answer that raised it.",
            "Next steps": "what happens next in the process, and who does it.",
            "My impressions": "a summary of the user's own notes about the candidate, in the user's terms; "
                + "empty when the user wrote none.",
        ]
    )

    /// A lecture, seminar or talk.
    public static let lecture = SummaryTemplate(
        id: "lecture",
        name: "Lecture / seminar",
        sections: ["Key concepts", "Examples", "Questions raised", "Follow-up reading"],
        instructions: "Keep the speaker's own definitions and examples, not general textbook versions.",
        titleKeywords: ["lecture", "seminar", "talk", "class", "reading group"],
        about: "It is a lecture, seminar or talk, and the notes are study notes. The goal of the notes is to let "
            + "the user revise the material without the recording.",
        topicGuidance: "Each main part of the talk is one topic, in the order it was presented.",
        sectionRules: [
            "Key concepts": "each concept, defined in one sentence as the speaker explained it.",
            "Examples": "each example the speaker used, and what it illustrated.",
            "Questions raised": "questions from the audience or the speaker, with the answer if one was given.",
            "Follow-up reading": "papers, books, links or names the speaker pointed to.",
        ]
    )

    /// Every built-in template, in the order shown to the user.
    public static let all: [SummaryTemplate] = [general, oneToOne, standup, interview, lecture]
}
