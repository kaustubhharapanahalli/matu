import Foundation
import MatuCore
import MatuPlatform

/// Imports recordings dropped in the inbox folder as in-person meetings,
/// one at a time. It checks the folder every 10
/// seconds and starts an import only while nothing is recording or being
/// processed, so it never competes with a live meeting.
@MainActor
final class InboxWatcher {
    static let shared = InboxWatcher()

    /// Seconds between scans; with `InboxRules.settle` this lets a file
    /// arriving through iCloud finish before it is read.
    nonisolated private static let interval: TimeInterval = 10

    private var timer: Timer?
    private var previousSizes: [String: Int64] = [:]
    private var preparedFolder: URL?
    private var busy = false
    /// Files taken in whose move out of the inbox failed. They are skipped
    /// until Matu restarts, so a stuck file is never imported twice.
    private var stuck: Set<String> = []

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { _ in
            Task { @MainActor in await InboxWatcher.shared.scan() }
        }
    }

    private func scan() async {
        let model = AppModel.shared
        guard model.settings.watchInbox else {
            previousSizes = [:]
            preparedFolder = nil
            model.inboxProblem = nil
            return
        }
        guard !busy else { return }
        let folder = model.settings.inboxFolderURL
        if preparedFolder != folder {
            do {
                try InboxFolder.prepare(folder)
                preparedFolder = folder
                model.inboxProblem = nil
            } catch InboxFolder.Problem.parentMissing(let parent) {
                let shown = InboxRules.displayPath(parent)
                model.inboxProblem = shown.hasPrefix("iCloud Drive")
                    ? "iCloud Drive is off on this Mac. Turn it on in System Settings → Apple Account → iCloud, or choose another folder."
                    : "\(shown) does not exist. Choose another folder."
                return
            } catch {
                model.inboxProblem = error.localizedDescription
                return
            }
        }
        let files = InboxFolder.list(folder).filter { !stuck.contains($0.name) }
        InboxFolder.requestDownloads(in: folder, files: files)
        let ready = InboxRules.ready(files, previousSizes: previousSizes, now: Date())
        previousSizes = InboxRules.sizes(files)
        guard let next = ready.first, model.recorder.phase == .idle, model.processingIDs.isEmpty else { return }

        busy = true
        defer { busy = false }
        let url = folder.appendingPathComponent(next.name)
        let recordedAt = InboxRules.recordedAt(next)
        let title = InboxRules.title(forFileName: next.name) ?? Meeting.defaultTitle(for: recordedAt, mode: .inPerson)
        let id = await model.takeIn(url, title: title, mode: .inPerson, createdAt: recordedAt)
        do {
            try InboxFolder.move(url, to: id == nil ? InboxRules.failedFolder : InboxRules.importedFolder)
        } catch {
            stuck.insert(next.name)
            model.show(error)
        }
        if let id { await model.process(id) }
    }
}
