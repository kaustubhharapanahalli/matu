import Foundation

/// Builds the prompt for a short follow-up email after a meeting.
///
/// The model gets the overview and every section (owners included, times
/// left out because they mean nothing to a reader of an email). The user's
/// own notes are *not* included: they are private working notes, and an email
/// is sent to other people. The model is asked for plain text with a
/// `Subject:` first line, so the answer can be pasted into any mail client.
public enum FollowUpDrafter {
    /// Chat messages asking for a follow-up email.
    ///
    /// - Parameters:
    ///   - summary: The validated meeting summary.
    ///   - title: The meeting title.
    ///   - attendees: Display names of the other attendees; may be empty.
    /// - Returns: A system message (email rules) and a user message (the summary
    ///   as plain text). Send with temperature 0 and a fixed seed.
    public static func messages(summary: Summary, title: String, attendees: [String]) -> [ChatMessage] {
        let system = """
            You write short follow-up emails after meetings, on behalf of the user ("Me"). \
            Write in plain text. No Markdown: no headings, no bold, no tables; use "- " for list items.

            Rules:
            - The first line is "Subject: " followed by a short subject. Then a blank line, then the body.
            - Greet the attendees by name if they are known; otherwise use a general greeting.
            - Thank them in one sentence, then list the decisions and the action items with their owners.
            - Mention open questions only if there are any.
            - Keep the body under 150 words. Do not sign with a name.
            - Use only what the summary says. Do not add commitments, dates or names that are not in it.
            """
        var lines = [
            "Meeting: \(title)",
            "Attendees: \(attendees.isEmpty ? "(not known)" : attendees.joined(separator: ", "))",
            "",
            "Overview: \(summary.overview.trimmingCharacters(in: .whitespacesAndNewlines))",
        ]
        if !summary.topics.isEmpty {
            lines.append("")
            lines.append("Topics discussed:")
            for topic in summary.topics { lines.append("- \(topic.title)") }
        }
        for section in summary.sections {
            lines.append("")
            lines.append("\(section.title):")
            if section.items.isEmpty {
                lines.append("- (none)")
            } else {
                for item in section.items {
                    lines.append("- \(item.text)" + (item.owner.map { " (owner: \($0))" } ?? ""))
                }
            }
        }
        return [ChatMessage(role: .system, content: system),
                ChatMessage(role: .user, content: lines.joined(separator: "\n"))]
    }
}
