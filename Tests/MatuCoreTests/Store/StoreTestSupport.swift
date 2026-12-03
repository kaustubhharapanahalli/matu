import Foundation
@testable import MatuCore

/// A fresh, empty directory under the system temp folder, removed on `deinit`.
final class TempRoot {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("matu-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        // Restore write permission on anything a test made read-only, then delete.
        if let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let item as URL in items {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: item.path)
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }
}

/// A trash can that moves items into a folder the test owns, so tests never
/// touch the user's real Trash.
struct FolderTrash: TrashCan {
    let folder: URL
    func trash(_ item: URL) throws -> URL? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(item.lastPathComponent)
        try FileManager.default.moveItem(at: item, to: dest)
        return dest
    }
}

/// A trash can that is never available, as on a volume without a Trash.
struct UnavailableTrash: TrashCan {
    struct NoTrash: Error {}
    func trash(_ item: URL) throws -> URL? { throw NoTrash() }
}

enum StoreFixtures {
    static let baseDate = Date(timeIntervalSince1970: 1_796_000_000)

    static func meeting(
        id: String = "2026-11-30_140000_abcd",
        title: String = "Advisor sync",
        offset: TimeInterval = 0,
        mode: CaptureMode = .call
    ) -> Meeting {
        Meeting(
            id: id,
            title: title,
            createdAt: baseDate.addingTimeInterval(offset),
            duration: 2880,
            mode: mode,
            status: .ready,
            errorMessage: nil,
            summaryModel: "test-model",
            tags: ["advisor"]
        )
    }
}
