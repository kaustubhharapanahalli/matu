import Foundation

/// What a section of the Paper summary page holds; the view picks a layout from it.
public enum PageSectionKind: Hashable, Sendable {
    /// The summary's overview paragraph (shown as "Overview").
    case overview
    /// "Your notes, filled out": each note the user typed with the model's expansion.
    case notes
    /// An ordinary template section such as "Decisions".
    case section
    /// An action-item section, whose lines can be ticked.
    case actions
    /// "People": each line's `title` is a name and its `text` the role, or empty.
    case people
    /// One topic: its title is the label, `intro` its summary, and each line a
    /// point with its bold `title` lead-in.
    case topic
}

/// One line of the page: an optional time for the left margin and its text.
public struct PageLine: Hashable, Sendable {
    /// Seconds from the start, shown in the margin and used to jump to the transcript; `nil` hangs nothing.
    public var time: Double?
    /// A bold lead-in, used by filled notes (the note as typed, or "Mark").
    public var title: String?
    /// The body text.
    public var text: String
    /// The owner of an action item.
    public var owner: String?
    /// The `ActionItem.key` that ticks this line, for action sections only.
    public var actionKey: String?
    /// Whether the line came from a Mark rather than a typed note.
    public var isMark: Bool

    /// Creates a line; every parameter sets the property of the same name.
    public init(time: Double?, title: String? = nil, text: String, owner: String? = nil,
                actionKey: String? = nil, isMark: Bool = false) {
        self.time = time
        self.title = title
        self.text = text
        self.owner = owner
        self.actionKey = actionKey
        self.isMark = isMark
    }
}

/// A titled block of the page, drawn as a small-caps label over a rule.
public struct PageSection: Hashable, Sendable {
    /// What kind of block this is.
    public var kind: PageSectionKind
    /// The label as shown, before small-caps styling.
    public var label: String
    /// The block's lines, in order.
    public var lines: [PageLine]
    /// Prose shown under the label before the lines: a topic's summary.
    public var intro: String
    /// Where the block starts in the recording, for a topic; hung in the margin.
    public var time: Double?

    /// Creates a section; every parameter sets the property of the same name.
    public init(kind: PageSectionKind, label: String, lines: [PageLine], intro: String = "", time: Double? = nil) {
        self.kind = kind
        self.label = label
        self.lines = lines
        self.intro = intro
        self.time = time
    }
}

/// Lays a `Summary` out as the Paper page: the overview, People, the
/// action-item sections (first, so the to-dos are seen at once), "Your notes,
/// filled out", one block per topic, then the template's other sections.
public enum SummaryPage {
    /// The heading of the filled-notes section.
    public static let notesLabel = "Your notes, filled out"
    /// The heading of the people list.
    public static let peopleLabel = "People"

    /// The page's sections.
    /// - Parameters:
    ///   - summary: The summary.
    ///   - done: Keys of ticked action items; they lower the "N open" count.
    /// - Returns: Sections in page order. A blank overview, an empty people or
    ///   notes list and an empty template section (action items included) are
    ///   left out, so the page never shows a label over nothing. A topic is
    ///   always shown, even with no summary or points, because its title is
    ///   itself what was discussed.
    public static func sections(_ summary: Summary, done: Set<String>) -> [PageSection] {
        var out: [PageSection] = []
        let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overview.isEmpty {
            out.append(PageSection(kind: .overview, label: "Overview", lines: [PageLine(time: nil, text: overview)]))
        }
        if !summary.people.isEmpty {
            out.append(PageSection(kind: .people, label: peopleLabel,
                                   lines: summary.people.map { PageLine(time: nil, title: $0.name, text: $0.role) }))
        }

        var keys = ActionItems.items(in: summary).makeIterator()
        for section in summary.sections where ActionItems.isActionSection(section.title) {
            var lines: [PageLine] = []
            for item in section.items {
                let key = keys.next()?.key
                lines.append(PageLine(time: item.time, text: item.text, owner: item.owner, actionKey: key))
            }
            if lines.isEmpty { continue }
            let open = lines.filter { !done.contains($0.actionKey ?? "") }.count
            let label = open == 0 ? "\(section.title) · all done" : "\(section.title) · \(open) open"
            out.append(PageSection(kind: .actions, label: label, lines: lines))
        }

        if !summary.filledNotes.isEmpty {
            out.append(PageSection(kind: .notes, label: notesLabel, lines: summary.filledNotes.map { f in
                let typed = f.note.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return PageLine(time: f.note.time, title: typed.isEmpty && f.note.isMark ? "Mark" : typed,
                                text: f.detail, isMark: f.note.isMark)
            }))
        }

        for topic in summary.topics {
            out.append(PageSection(kind: .topic, label: topic.title,
                                   lines: topic.points.map { PageLine(time: $0.time, title: $0.label, text: $0.text) },
                                   intro: topic.summary, time: topic.time))
        }

        for section in summary.sections where !ActionItems.isActionSection(section.title) && !section.items.isEmpty {
            out.append(PageSection(kind: .section, label: section.title,
                                   lines: section.items.map { PageLine(time: $0.time, text: $0.text, owner: $0.owner) }))
        }
        return out
    }

    /// The text hung in the left margin for a time.
    /// - Parameter time: Seconds, or `nil`.
    /// - Returns: `mm:ss` (or `h:mm:ss`), or an empty string when there is no time.
    public static func marginLabel(_ time: Double?) -> String {
        time.map(TimeDisplay.elapsed) ?? ""
    }
}

/// One of the quiet actions under the page title.
public struct PageAction: Hashable, Sendable {
    /// Which action this is.
    public enum Kind: Hashable, Sendable { case summarizeAgain, copyMarkdown, draftFollowUp, showInFinder }
    /// Which action this is.
    public var kind: Kind
    /// The action's title.
    public var title: String
    /// Why the action is unavailable, shown as its help text; `nil` when enabled.
    public var disabledReason: String?
}

/// The action line under the page title, in the order the design shows.
public enum PageActions {
    /// - Parameters:
    ///   - hasTranscript: Whether the meeting has a transcript.
    ///   - hasSummary: Whether it has a summary.
    ///   - isProcessing: Whether it is recording, transcribing or summarising now.
    /// - Returns: Summarise again, Copy Markdown, Draft follow-up, Show in Finder.
    public static func list(hasTranscript: Bool, hasSummary: Bool, isProcessing: Bool) -> [PageAction] {
        let again: String? = isProcessing ? "Matu is still working on this meeting."
            : hasTranscript ? nil : "There is no transcript to summarise yet."
        let needsSummary: String? = hasSummary ? nil : "There is no summary yet."
        return [
            PageAction(kind: .summarizeAgain, title: "Summarise again", disabledReason: again),
            PageAction(kind: .copyMarkdown, title: "Copy Markdown", disabledReason: needsSummary),
            PageAction(kind: .draftFollowUp, title: "Draft follow-up", disabledReason: needsSummary),
            PageAction(kind: .showInFinder, title: "Show in Finder", disabledReason: nil),
        ]
    }
}
