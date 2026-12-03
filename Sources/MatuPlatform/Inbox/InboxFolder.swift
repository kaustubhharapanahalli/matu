import Foundation
import MatuCore

/// The inbox folder on disk: lists what is in it,
/// asks iCloud for files still in the cloud, and moves handled files aside.
/// Which files to import is decided by `InboxRules`.
public enum InboxFolder {
    /// Why the inbox folder cannot be used.
    public enum Problem: Error, Equatable, Sendable {
        /// The folder's parent does not exist, so it is not created. For the
        /// default folder this means iCloud Drive is off on this Mac.
        case parentMissing(String)
    }

    /// Creates the folder if it is missing. Its parent must exist: Matu
    /// never creates an iCloud Drive folder tree when iCloud Drive is off.
    /// - Throws: ``Problem/parentMissing(_:)``, or the file system's error.
    public static func prepare(_ folder: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) { return }
        let parent = folder.deletingLastPathComponent()
        guard fm.fileExists(atPath: parent.path) else { throw Problem.parentMissing(parent.path) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    /// The regular files at the top of `folder`, sorted by name. Subfolders
    /// (Imported, Failed) are skipped.
    /// - Returns: An empty array when the folder is missing or unreadable;
    ///   the next scan tries again.
    public static func list(_ folder: URL) -> [InboxFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                                      .creationDateKey, .ubiquitousItemDownloadingStatusKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: []) else { return [] }
        return urls.compactMap { url -> InboxFile? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return nil }
            let modified = v.contentModificationDate ?? .distantPast
            // Outside iCloud the status is nil, and the file is local.
            let downloaded = v.ubiquitousItemDownloadingStatus.map { $0 == .current } ?? true
            return InboxFile(name: url.lastPathComponent, size: Int64(v.fileSize ?? 0), modified: modified,
                             created: v.creationDate ?? modified, isDownloaded: downloaded)
        }
        .sorted { $0.name < $1.name }
    }

    /// Asks iCloud to download every candidate still in the cloud: files
    /// whose contents are not on this Mac, and old-style `.name.icloud`
    /// placeholders. Errors are ignored; the next scan asks again.
    public static func requestDownloads(in folder: URL, files: [InboxFile]) {
        for f in files {
            let target: String? = InboxRules.placeholderTarget(f.name)
                ?? (InboxRules.isCandidate(f.name) && !f.isDownloaded ? f.name : nil)
            guard let target else { continue }
            try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(target))
        }
    }

    /// Moves `file` into `subfolder` beside it, creating the subfolder, under
    /// a new name if one is taken.
    /// - Returns: Where the file now is.
    @discardableResult
    public static func move(_ file: URL, to subfolder: String) throws -> URL {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent().appendingPathComponent(subfolder)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let taken = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
        let dest = dir.appendingPathComponent(InboxRules.uniqueName(file.lastPathComponent, taken: taken))
        try fm.moveItem(at: file, to: dest)
        return dest
    }
}
