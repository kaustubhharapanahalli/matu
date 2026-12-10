import MatuCore
import SwiftUI

// The Meeting menu in the menu bar, and Help ▸ How Matu Works. Why: the
// page's own action row became a ⋯ toolbar menu, and a toolbar menu's
// shortcuts only work while it is open, so the shortcuts live here, where
// macOS shows and dispatches them.

/// What the open meeting page can do, published while it has focus.
struct MeetingActions {
    let copyMarkdown: (() -> Void)?
    let draftFollowUp: (() -> Void)?
    let tagWhoSpoke: (() -> Void)?
    let whoWasHere: (() -> Void)?
    let showInFinder: () -> Void
}

private struct MeetingActionsKey: FocusedValueKey { typealias Value = MeetingActions }

extension FocusedValues {
    var meetingActions: MeetingActions? {
        get { self[MeetingActionsKey.self] }
        set { self[MeetingActionsKey.self] = newValue }
    }
}

struct MeetingCommands: Commands {
    @FocusedValue(\.meetingActions) private var actions

    var body: some Commands {
        CommandMenu("Meeting") {
            Button("Copy Markdown") { actions?.copyMarkdown?() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(actions?.copyMarkdown == nil)
            Button("Draft Follow-up…") { actions?.draftFollowUp?() }
                .disabled(actions?.draftFollowUp == nil)
            Divider()
            Button("Tag Who Spoke…") { actions?.tagWhoSpoke?() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(actions?.tagWhoSpoke == nil)
            Button("Who Was Here…") { actions?.whoWasHere?() }
                .disabled(actions?.whoWasHere == nil)
            Divider()
            Button("Show in Finder") { actions?.showInFinder() }
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .help) {
            Button("How Matu Works") { WindowRouter.shared.open("about") }
        }
    }
}
