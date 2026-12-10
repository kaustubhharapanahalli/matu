import AppKit
import MatuCore
import SwiftUI

/// Registers the bundled fonts and runs `AppModel.launch()` once AppKit is
/// up, before any menu is opened.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Ros.registerFonts()
            AppModel.shared.launch()
            AppSwitcherPresence.shared.start()
            CallPrompter.shared.start()
            InboxWatcher.shared.start()
        }
    }
}

/// Matu: a menu-bar recorder (no Dock icon; `LSUIElement` is set in the
/// bundle's Info.plist), with the library and settings as normal windows.
/// While one of those windows is open, Matu is also in the app switcher
/// and the Dock (`AppSwitcherPresence`).
@main
struct MatuApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ViewState private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(model: model)
        } label: {
            MenuBarLabel(recorder: model.recorder)
        }
        .menuBarExtraStyle(.window)

        Window("Matu", id: "library") {
            LibraryView(model: model)
                .frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 1040, height: 680)
        .commands { MeetingCommands() }

        Window("Settings", id: "settings") {
            SettingsView(model: model)
                .frame(minWidth: 720, minHeight: 520)
        }
        .defaultSize(width: 820, height: 640)

        Window("People", id: "people") {
            PersonasView(model: model)
                .frame(minWidth: 640, minHeight: 420)
        }
        .defaultSize(width: 760, height: 520)

        Window("Who was here?", id: "roster") {
            RosterView(model: model)
                .frame(minWidth: 500, minHeight: 360)
        }
        .defaultSize(width: 520, height: 600)

        Window("How Matu works", id: "about") {
            HowItWorksView()
        }
        .windowResizability(.contentSize)
    }
}

/// The menu-bar icon: the Matu mark (ಮಾತು written as "ma") when idle; the recording glyph and the
/// timer while recording. Menu-bar images are templates, so the bar draws them
/// in its own colour.
struct MenuBarLabel: View {
    let recorder: RecorderController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        icon.task { WindowRouter.shared.openWindow = openWindow }
    }

    @ViewBuilder private var icon: some View {
        switch recorder.phase {
        case .recording:
            HStack(spacing: 3) {
                Image(nsImage: .glyph(.recording, size: 16))
                Text(TimeDisplay.elapsed(recorder.elapsed)).monospacedDigit()
            }
        case .paused:
            HStack(spacing: 3) {
                Image(systemName: "pause.circle.fill")
                Text(TimeDisplay.elapsed(recorder.elapsed)).monospacedDigit()
            }
        case .starting, .stopping, .processing:
            Image(systemName: "ellipsis.circle")
        case .idle:
            Image(nsImage: .logoGlyph).accessibilityLabel("Matu")
        }
    }
}
