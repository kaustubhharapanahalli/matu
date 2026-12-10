import Foundation

/// One action item from a summary, with a stable key for its ticked state.
public struct ActionItem: Hashable, Sendable {
    /// Stable across re-renders and re-summaries that keep the same text:
    /// the item's text, lower-cased with whitespace collapsed, plus `#n` for
    /// the n-th repeat of the same text.
    public var key: String
    /// The item as the summary wrote it.
    public var text: String
    /// The person responsible, when the summary names one.
    public var owner: String?
    /// The transcript time the item rests on, in seconds, when the summary gives one.
    public var time: Double?

    /// Creates an item; every parameter sets the property of the same name.
    public init(key: String, text: String, owner: String?, time: Double?) {
        self.key = key
        self.text = text
        self.owner = owner
        self.time = time
    }
}

/// Finds a summary's action items and tracks which are ticked.
///
/// The Summary format has no "done" flag, so ticks are kept by the app,
/// keyed by `ActionItem.key`.
public enum ActionItems {
    /// Section titles (compared case-insensitively) that hold action items.
    public static let sectionTitles = ["action items", "next steps"]

    /// Whether a section holds action items.
    public static func isActionSection(_ title: String) -> Bool {
        sectionTitles.contains(normalized(title))
    }

    /// Every action item in the summary, in section then item order.
    /// - Parameter summary: The summary.
    /// - Returns: The items with their keys.
    public static func items(in summary: Summary) -> [ActionItem] {
        var seen: [String: Int] = [:]
        var out: [ActionItem] = []
        for section in summary.sections where isActionSection(section.title) {
            for item in section.items {
                let base = normalized(item.text)
                let n = seen[base, default: 0]
                seen[base] = n + 1
                out.append(ActionItem(key: n == 0 ? base : "\(base)#\(n + 1)",
                                      text: item.text, owner: item.owner, time: item.time))
            }
        }
        return out
    }

    /// Items not in `done`.
    /// - Parameters:
    ///   - summary: The summary, or `nil` when there is none (count 0).
    ///   - done: Keys of ticked items.
    /// - Returns: The number of open action items.
    public static func openCount(_ summary: Summary?, done: Set<String>) -> Int {
        guard let summary else { return 0 }
        return items(in: summary).filter { !done.contains($0.key) }.count
    }

    /// The items as a Markdown task list, for "Copy as checklist".
    /// - Parameters:
    ///   - items: The items.
    ///   - done: Keys of ticked items.
    /// - Returns: `- [ ] text (owner)` lines, ticked as `- [x]`, each ending
    ///   in a newline. Empty when there are no items.
    public static func checklist(_ items: [ActionItem], done: Set<String>) -> String {
        items.map { item in
            let box = done.contains(item.key) ? "- [x] " : "- [ ] "
            let owner = item.owner.map { " (\($0))" } ?? ""
            return box + oneLine(item.text) + owner + "\n"
        }.joined()
    }

    static func normalized(_ s: String) -> String {
        oneLine(s).lowercased()
    }

    static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }
}

/// Whether an action item's owner is someone Matu knows was there.
///
/// Why: the summary model names owners from what it heard, and on a shared
/// call track it can guess wrong. The page draws a confirmed owner as a
/// solid chip and any other as a dashed one, so a guess is not read as fact.
public enum ActionItemOwner {
    /// - Parameters:
    ///   - owner: The owner the summary gave.
    ///   - present: Names of the people ticked as present.
    /// - Returns: `true` when the owner matches a present name, ignoring case
    ///   and surrounding spaces; `false` for a blank owner.
    public static func isConfirmed(_ owner: String, present: [String]) -> Bool {
        let key = PersonaBook.nameKey(owner)
        guard !key.isEmpty else { return false }
        return present.contains { PersonaBook.nameKey($0) == key }
    }
}
