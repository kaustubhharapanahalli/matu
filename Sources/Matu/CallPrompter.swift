import AppKit
import MatuCore
import MatuPlatform
import UserNotifications

/// Asks whether to record when a call starts (`CallStart`): checks every
/// three seconds which apps use the microphone, and posts a notification with
/// a "Record call" button when a call app or browser starts to. Clicking the
/// notification itself also records. Off when the "Ask to record when a call
/// starts" setting is off.
@MainActor
final class CallPrompter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CallPrompter()

    nonisolated private static let category = "call-start"
    nonisolated private static let requestID = "call-start"
    nonisolated private static let recordAction = "record"
    private static let interval: TimeInterval = 3

    private var timer: Timer?
    private var previous: [String] = []
    private var lastAsked: [String: Date] = [:]
    private var shownFor: String?
    private var asked = false

    /// Installs the notification delegate and starts checking. Asks for no
    /// permission; that happens the first time a call is noticed.
    func start() {
        guard Bundle.main.bundleIdentifier != nil, timer == nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [UNNotificationAction(identifier: Self.recordAction, title: "Record call", options: [])],
            intentIdentifiers: [])])
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { _ in
            Task { @MainActor in CallPrompter.shared.check() }
        }
    }

    private func check() {
        let model = AppModel.shared
        let users = CallStart.microphoneUsers()
        defer { previous = users }
        // The call ended, or Matu is recording it: the question is stale.
        if let id = shownFor, model.recorder.phase != .idle
            || !users.contains(where: { CallStart.callApp(forProcess: $0)?.bundleID == id }) {
            withdraw()
        }
        guard let app = CallStart.appToAskAbout(micUsers: users, previousMicUsers: previous,
                                                recorderIdle: model.recorder.phase == .idle,
                                                enabled: model.settings.askToRecordCalls,
                                                now: Date(), lastAsked: lastAsked) else { return }
        lastAsked[app.bundleID] = Date()
        post(app)
    }

    private func post(_ app: CallApp) {
        let center = UNUserNotificationCenter.current()
        shownFor = app.bundleID
        Task {
            if !asked {
                asked = true
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            let content = UNMutableNotificationContent()
            content.title = "Record this call?"
            content.body = "\(app.name) is using the microphone. Click to record it with Matu."
            content.categoryIdentifier = Self.category
            content.userInfo = ["bundleID": app.bundleID]
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: Self.requestID, content: content, trigger: nil))
        }
    }

    private func withdraw() {
        shownFor = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.requestID])
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        guard content.categoryIdentifier == Self.category,
              [Self.recordAction, UNNotificationDefaultActionIdentifier].contains(response.actionIdentifier),
              let id = content.userInfo["bundleID"] as? String else { return }
        await MainActor.run { CallPrompter.shared.record(bundleID: id) }
    }

    private func record(bundleID: String) {
        withdraw()
        let model = AppModel.shared
        guard model.recorder.phase == .idle, let app = CallAppDetector.callApp(forBundleID: bundleID) else { return }
        Task { await model.startRecording(mode: .call, callApp: app, templateID: nil) }
    }
}
