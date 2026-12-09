import Foundation

/// Renders a `Summary` as the meeting's `summary.md`.
///
/// Layout, in the order the summary page shows it: `# title`, the overview,
/// "People" with each role, the action-item sections as task lists, "Your
/// notes, filled out" with each note (◆ for a Mark) and its detail indented
/// beneath, "Topics" with one `###` heading per topic, its summary and its
/// points (the label in bold), then the remaining sections, and a provenance
/// line naming the model. Times show as a `[mm:ss]` prefix, owners as
/// `(owner: …)`, and an empty section as `_None._`; an empty People, notes or
/// Topics block is left out. The output is a pure function of its inputs and
/// ends in one newline.
public enum SummaryRenderer {
    /// The heading of the filled-notes section.
    public static let notesHeading = "Your notes, filled out"

    /// Renders `summary.md`.
    ///
    /// - Parameters:
    ///   - s: The validated summary.
    ///   - title: The meeting title, used as the top heading.
    /// - Returns: Markdown text ending in a single newline.
    public static func markdown(_ s: Summary, title: String) -> String {
        var blocks: [String] = ["# \(oneLine(title))"]
        let overview = s.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overview.isEmpty { blocks.append(overview) }

        if !s.people.isEmpty {
            blocks.append("## People")
            blocks.append(s.people.map(personLine).joined(separator: "\n"))
        }

        let actions = s.sections.filter { ActionItems.isActionSection($0.title) }
        for section in actions {
            blocks.append("## \(oneLine(section.title))")
            blocks.append(section.items.isEmpty ? "_None._" : section.items.map { "- [ ] " + itemText($0) }
                .joined(separator: "\n"))
        }

        if !s.filledNotes.isEmpty {
            blocks.append("## \(notesHeading)")
            blocks.append(s.filledNotes.map(noteEntry).joined(separator: "\n"))
        }

        if !s.topics.isEmpty {
            blocks.append("## Topics")
            for topic in s.topics {
                blocks.append("### \(timePrefix(topic.time))\(oneLine(topic.title))")
                let summary = oneLine(topic.summary)
                if !summary.isEmpty { blocks.append(summary) }
                if !topic.points.isEmpty { blocks.append(topic.points.map(pointLine).joined(separator: "\n")) }
            }
        }

        for section in s.sections where !ActionItems.isActionSection(section.title) {
            blocks.append("## \(oneLine(section.title))")
            blocks.append(section.items.isEmpty ? "_None._" : section.items.map { "- " + itemText($0) }
                .joined(separator: "\n"))
        }

        blocks.append("---")
        blocks.append("_Summarised by \(oneLine(s.model))._")
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func personLine(_ p: SummaryPerson) -> String {
        let role = oneLine(p.role)
        return "- \(oneLine(p.name))" + (role.isEmpty ? "" : ": \(role)")
    }

    private static func pointLine(_ p: SummaryPoint) -> String {
        let label = p.label.map(oneLine).map { "**\($0):** " } ?? ""
        return "- \(timePrefix(p.time))\(label)\(oneLine(p.text))"
    }

    private static func timePrefix(_ t: Double?) -> String {
        t.map { "[\(SummaryTimestamp.format($0))] " } ?? ""
    }

    private static func itemText(_ item: SummaryItem) -> String {
        var line = "\(timePrefix(item.time))\(oneLine(item.text))"
        if let owner = item.owner { line += " (owner: \(oneLine(owner)))" }
        return line
    }

    private static func noteEntry(_ filled: FilledNote) -> String {
        let text = oneLine(filled.note.text)
        let label: String
        if filled.note.isMark {
            label = "◆ \(timePrefix(filled.note.time))\(text.isEmpty ? "Mark" : text)"
        } else {
            label = "\(timePrefix(filled.note.time))\(text)"
        }
        let detail = filled.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let detailLines = detail.isEmpty
            ? ["_Nothing found in the transcript._"]
            : detail.split(separator: "\n", omittingEmptySubsequences: true).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
        return (["- \(label)"] + detailLines.map { "  \($0)" }).joined(separator: "\n")
    }

    /// Collapses line breaks and runs of spaces so text stays on its list line.
    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
