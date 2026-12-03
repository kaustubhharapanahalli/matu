import Foundation

/// Renders a `Summary` as the meeting's `summary.md`.
///
/// Layout: `# title`, the overview, one `##` heading per section with its
/// items as a list (`[mm:ss]` prefix when timed, `(owner: …)` when owned,
/// `_None._` when empty), then "Your notes, filled out" with each note (◆ for
/// a Mark) and its detail indented beneath, and a provenance line naming the
/// model. The output is a pure function of its inputs and ends in one newline.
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

        for section in s.sections {
            blocks.append("## \(oneLine(section.title))")
            blocks.append(section.items.isEmpty ? "_None._" : section.items.map(itemLine).joined(separator: "\n"))
        }

        if !s.filledNotes.isEmpty {
            blocks.append("## \(notesHeading)")
            blocks.append(s.filledNotes.map(noteEntry).joined(separator: "\n"))
        }

        blocks.append("---")
        blocks.append("_Summarised by \(oneLine(s.model))._")
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func timePrefix(_ t: Double?) -> String {
        t.map { "[\(SummaryTimestamp.format($0))] " } ?? ""
    }

    private static func itemLine(_ item: SummaryItem) -> String {
        var line = "- \(timePrefix(item.time))\(oneLine(item.text))"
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
