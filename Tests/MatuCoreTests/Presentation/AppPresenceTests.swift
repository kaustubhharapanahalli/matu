import Testing
@testable import MatuCore

@Suite("App presence: in the app switcher while a window is open")
struct AppPresenceTests {
    typealias W = AppPresence.WindowInfo
    static let library = W(isVisible: true, isTitled: true, isPanel: false, isSheet: false)
    static let menu = W(isVisible: true, isTitled: false, isPanel: true, isSheet: false)
    static let notepad = W(isVisible: true, isTitled: true, isPanel: true, isSheet: false)
    static let sheet = W(isVisible: true, isTitled: true, isPanel: false, isSheet: true)
    static let closed = W(isVisible: false, isTitled: true, isPanel: false, isSheet: false)

    @Test func anOpenWindowPutsMatuInTheSwitcher() {
        #expect(AppPresence.inAppSwitcher([Self.library]))
        #expect(AppPresence.inAppSwitcher([Self.menu, Self.closed, Self.library]))
    }

    @Test func menuPanelsSheetsAndHiddenWindowsDoNot() {
        #expect(!AppPresence.inAppSwitcher([]))
        #expect(!AppPresence.inAppSwitcher([Self.menu]))
        #expect(!AppPresence.inAppSwitcher([Self.notepad]))
        #expect(!AppPresence.inAppSwitcher([Self.sheet]))
        #expect(!AppPresence.inAppSwitcher([Self.closed]))
    }

    @Test func determinism() {
        let ws = [Self.menu, Self.library, Self.sheet]
        #expect(AppPresence.inAppSwitcher(ws) == AppPresence.inAppSwitcher(ws.reversed()))
    }
}
