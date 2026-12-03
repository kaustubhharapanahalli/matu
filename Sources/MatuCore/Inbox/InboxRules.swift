import Foundation

// The inbox folder: recordings dropped in it, from a
// phone through iCloud Drive or by hand, become in-person meetings.

/// One file at the top of the inbox folder, as the scan saw it.
public struct InboxFile: Hashable, Sendable {
    /// The file name, with its extension.
    public var name: String
    /// Size in bytes.
    public var size: Int64
    /// Last modification date. A file is imported only once this is `settle`
    /// seconds old, and ready files are taken oldest first.
    public var modified: Date
    /// Creation date; with `modified`, it dates the recording (`recordedAt`).
    public var created: Date
    /// `false` while iCloud still holds the file's contents.
    public var isDownloaded: Bool

    /// Creates a file record; every parameter sets the property of the same name.
    public init(name: String, size: Int64, modified: Date, created: Date, isDownloaded: Bool) {
        self.name = name
        self.size = size
        self.modified = modified
        self.created = created
        self.isDownloaded = isDownloaded
    }
}

/// Which inbox files are ready to import, and what they become. Pure: the
/// app lists the folder and passes what it saw.
public enum InboxRules {
    /// Extensions imported: what AVFoundation reads, and what Voice Memos and
    /// common phone recorders save.
    public static let extensions: Set<String> = ["m4a", "mp3", "wav", "caf", "aac", "aif", "aiff", "mp4", "mov", "m4v"]

    /// How long a file must be left unchanged before it is imported. A file
    /// still arriving through iCloud or a copy keeps changing; 10 seconds
    /// and an unchanged size across two scans rule that out.
    public static let settle: TimeInterval = 10

    /// The subfolder an imported file is moved to, so it is never imported twice.
    public static let importedFolder = "Imported"
    /// The subfolder a file that could not be read is moved to, so a bad file
    /// is not retried for ever.
    public static let failedFolder = "Failed"

    /// `true` for a visible audio or video file. Hidden files, including
    /// iCloud's `.name.icloud` placeholders, are not candidates.
    public static func isCandidate(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return extensions.contains(ext)
    }

    /// For an iCloud placeholder (`.Talk.m4a.icloud`, a file not yet
    /// downloaded), the name of the file to ask iCloud for.
    /// - Returns: `nil` for anything else, or a placeholder of a non-candidate.
    public static func placeholderTarget(_ name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        let inner = String(name.dropFirst().dropLast(".icloud".count))
        return isCandidate(inner) ? inner : nil
    }

    /// Sizes by name, kept between scans to tell a settled file from a growing one.
    public static func sizes(_ files: [InboxFile]) -> [String: Int64] {
        Dictionary(files.map { ($0.name, $0.size) }, uniquingKeysWith: { a, _ in a })
    }

    /// The files ready to import, oldest first (ties by name).
    ///
    /// A file is ready when it is a candidate, downloaded, not empty, the
    /// same size as in the previous scan, and unchanged for ``settle``
    /// seconds. A file dated in the future is not ready until that time
    /// passes, so a wrong clock delays an import instead of rushing one.
    ///
    /// - Parameters:
    ///   - files: The files the scan saw.
    ///   - previousSizes: ``sizes(_:)`` of the previous scan.
    ///   - now: The time of this scan.
    public static func ready(_ files: [InboxFile], previousSizes: [String: Int64], now: Date) -> [InboxFile] {
        files.filter { f in
            isCandidate(f.name) && f.isDownloaded && f.size > 0 && previousSizes[f.name] == f.size
                && now.timeIntervalSince(f.modified) >= settle
        }
        .sorted { ($0.modified, $0.name) < ($1.modified, $1.name) }
    }

    /// The meeting title: the file name without its extension, trimmed.
    /// - Returns: `nil` when there is no name before the extension; the
    ///   default title is used then.
    public static func title(forFileName name: String) -> String? {
        let t = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        // NSString keeps ".m4a" whole (a dot file has no extension), so a
        // leading dot means there was no name before the extension.
        return t.isEmpty || t.hasPrefix(".") ? nil : t
    }

    /// When the recording was made, as near as the file tells: the earlier of
    /// its creation and modification dates. A copy can carry either one.
    public static func recordedAt(_ f: InboxFile) -> Date {
        min(f.created, f.modified)
    }

    /// `name`, or "name 2.ext", "name 3.ext" … if taken, so a move never
    /// overwrites a file.
    public static func uniqueName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !taken.contains(candidate) { return candidate }
            n += 1
        }
    }

    /// A folder path as Finder names it: the iCloud Drive folder
    /// (`~/Library/Mobile Documents/com~apple~CloudDocs`) reads "iCloud Drive".
    /// - Parameters:
    ///   - path: A path, with `~` or absolute.
    ///   - home: The home folder, to recognise an absolute iCloud path.
    public static func displayPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        let icloud = "Library/Mobile Documents/com~apple~CloudDocs"
        for root in ["~/\(icloud)", "\(home)/\(icloud)"] {
            if path == root { return "iCloud Drive" }
            if path.hasPrefix(root + "/") { return "iCloud Drive" + path.dropFirst(root.count) }
        }
        return path
    }
}
