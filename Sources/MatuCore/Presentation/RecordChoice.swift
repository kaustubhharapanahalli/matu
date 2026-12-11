import Foundation

/// One of the two record buttons in the menu-bar window.
public struct RecordButton: Hashable, Sendable {
    /// The capture mode the button starts.
    public var mode: CaptureMode
    /// The button's title.
    public var title: String
    /// The line under the title: which call app was found, or what is recorded.
    public var detail: String
    /// Whether this is the mode Matu detected; it is drawn filled.
    public var isDetected: Bool
    /// The keyboard shortcut shown on the detected button only.
    public var shortcut: String?
}

/// Chooses which record button is the default: "Record call" when a call app
/// is running, "Record in person" otherwise. ⇧⌘R starts the same one.
public enum RecordChoice {
    /// The global shortcut's label.
    public static let shortcut = "⇧⌘R"

    /// The mode the filled button and the shortcut start.
    /// - Parameter runningCallApps: Names of running call apps.
    public static func detectedMode(runningCallApps: [String]) -> CaptureMode {
        names(runningCallApps).isEmpty ? .inPerson : .call
    }

    /// Both buttons, call first.
    /// - Parameter runningCallApps: Names of running call apps, in detection order.
    public static func buttons(runningCallApps: [String]) -> [RecordButton] {
        let apps = names(runningCallApps)
        let call = !apps.isEmpty
        return [
            RecordButton(mode: .call, title: "Record call",
                         detail: call ? "\(apps.joined(separator: ", ")) detected" : "No call app running",
                         isDetected: call, shortcut: call ? shortcut : nil),
            RecordButton(mode: .inPerson, title: "Record in person", detail: "Uses this Mac's microphone",
                         isDetected: !call, shortcut: call ? nil : shortcut),
        ]
    }

    private static func names(_ apps: [String]) -> [String] {
        apps.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
