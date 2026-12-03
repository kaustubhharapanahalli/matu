import Foundation

/// Whether Matu appears in the app switcher (⌘-Tab) and the Dock.
///
/// Matu is a menu-bar app (`LSUIElement`), so by default macOS leaves it
/// out of both. That is right while only the menu is in use, but once the
/// library, Settings or People is open, the user expects to ⌘-Tab back to
/// it like any other window. So Matu becomes a regular app while such a
/// window is open, and a menu-bar app again when the last one closes.
///
/// Pure: the app passes a description of its windows.
public enum AppPresence {
    /// What the rule needs to know about one window.
    public struct WindowInfo: Hashable, Sendable {
        /// Whether the window is on screen.
        public var isVisible: Bool
        /// Has a title bar. The menu-bar window has none.
        public var isTitled: Bool
        /// A floating panel, such as the notepad or the menu-bar window.
        public var isPanel: Bool
        /// A sheet; it belongs to the window it is attached to.
        public var isSheet: Bool

        /// Describes one window; every parameter sets the property of the same name.
        public init(isVisible: Bool, isTitled: Bool, isPanel: Bool, isSheet: Bool) {
            self.isVisible = isVisible
            self.isTitled = isTitled
            self.isPanel = isPanel
            self.isSheet = isSheet
        }
    }

    /// `true` when at least one ordinary window is open: visible, titled,
    /// and neither a panel nor a sheet.
    ///
    /// - Parameter windows: The app's windows, in any order.
    public static func inAppSwitcher(_ windows: [WindowInfo]) -> Bool {
        windows.contains { $0.isVisible && $0.isTitled && !$0.isPanel && !$0.isSheet }
    }
}
