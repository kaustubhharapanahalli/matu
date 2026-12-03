import Foundation

/// Reads and writes meetings as folders of plain files.
///
/// Each meeting lives in `<root>/<meeting.id>/`, with the files named by
/// `MeetingFile`. Every write is atomic: the new content goes to a temporary
/// file that is then renamed over the old one, so a failed write leaves the
/// previous file intact. The store keeps no state besides its root, so several
/// instances on the same root are safe for single-file writes.
///
/// ```swift
/// let store = MeetingStore(root: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Meetings"))
/// let folder = try store.create(meeting)
/// try store.saveTranscript(segments, id: meeting.id)
/// let listing = try store.list()   // listing.problems lists unreadable folders
/// ```
public final class MeetingStore: Sendable {
    /// The folder that holds one sub-folder per meeting.
    public let root: URL
    private let trashCan: any TrashCan

    /// Creates a store on `root`. Nothing is read or created until first use.
    /// - Parameters:
    ///   - root: The meetings folder, `~/Meetings` in the app. Created by the
    ///     first `create`.
    ///   - trash: Where `moveToTrash` sends folders. Defaults to the Finder Trash.
    public init(root: URL, trash: any TrashCan = FinderTrash()) {
        self.root = root
        self.trashCan = trash
    }

    // MARK: - Paths

    /// The location of one file of one meeting. Does not touch the disk.
    /// - Parameters:
    ///   - file: Which file.
    ///   - meetingID: The meeting's id.
    /// - Returns: `<root>/<meetingID>/<file.fileName>`.
    /// - Throws: `StoreError.invalidID` if the id could address a path outside the root.
    public func url(for file: MeetingFile, meetingID: String) throws -> URL {
        try folderURL(meetingID).appendingPathComponent(file.fileName, isDirectory: false)
    }

    private func folderURL(_ id: String) throws -> URL {
        try Self.validate(id)
        return root.appendingPathComponent(id, isDirectory: true)
    }

    /// Rejects ids that are empty, hidden, or could escape the root.
    static func validate(_ id: String) throws {
        if id.isEmpty || id.hasPrefix(".") || id.contains("/") || id.contains("..") || id.contains("\0") {
            throw StoreError.invalidID(id)
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// The folder of an existing meeting, or `notFound`.
    func existingFolder(_ id: String) throws -> URL {
        let folder = try folderURL(id)
        guard isDirectory(folder) else { throw StoreError.notFound(id: id) }
        return folder
    }

    // MARK: - Meeting metadata

    /// Creates the folder for a new meeting and writes its `meeting.json`.
    /// - Parameter meeting: The meeting; its `id` names the folder.
    /// - Returns: The new folder.
    /// - Throws: `StoreError.invalidID`, `StoreError.alreadyExists` if the folder
    ///   exists (nothing is overwritten), `StoreError.writeFailed`.
    @discardableResult
    public func create(_ meeting: Meeting) throws -> URL {
        let folder = try folderURL(meeting.id)
        if FileManager.default.fileExists(atPath: folder.path) {
            throw StoreError.alreadyExists(id: meeting.id)
        }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            // Not intermediate: if another writer made the folder meanwhile, fail.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            if FileManager.default.fileExists(atPath: folder.path) {
                throw StoreError.alreadyExists(id: meeting.id)
            }
            throw StoreError.writeFailed(id: meeting.id, file: .meetingJSON, reason: error.localizedDescription)
        }
        do {
            try writeMeetingJSON(meeting, folder: folder)
        } catch {
            // The folder is ours and still empty; do not leave a meeting without metadata.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return folder
    }

    /// Overwrites `meeting.json` of an existing meeting.
    /// - Parameter meeting: The new metadata; `meeting.id` picks the folder.
    /// - Throws: `StoreError.notFound` if the meeting was never created,
    ///   `StoreError.invalidID`, `StoreError.writeFailed`.
    public func save(_ meeting: Meeting) throws {
        let folder = try existingFolder(meeting.id)
        try writeMeetingJSON(meeting, folder: folder)
    }

    private func writeMeetingJSON(_ meeting: Meeting, folder: URL) throws {
        let data: Data
        do {
            data = try StoreCoding.encoder().encode(StoredMeeting(meeting: meeting))
        } catch {
            throw StoreError.writeFailed(id: meeting.id, file: .meetingJSON, reason: error.localizedDescription)
        }
        try atomicWrite(data, to: folder.appendingPathComponent(MeetingFile.meetingJSON.fileName),
                        id: meeting.id, file: .meetingJSON)
    }

    /// Reads `meeting.json`.
    /// - Parameter id: The meeting id.
    /// - Returns: The decoded meeting.
    /// - Throws: `StoreError.notFound` (no folder or no `meeting.json`),
    ///   `StoreError.unsupportedSchemaVersion` (written by a newer app),
    ///   `StoreError.corrupt`, `StoreError.idMismatch`, `StoreError.invalidID`.
    public func load(id: String) throws -> Meeting {
        let fileURL = try url(for: .meetingJSON, meetingID: id)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { throw StoreError.notFound(id: id) }
        let data = try read(fileURL, id: id, file: .meetingJSON)
        let decoder = StoreCoding.decoder()
        let header: SchemaHeader
        do {
            header = try decoder.decode(SchemaHeader.self, from: data)
        } catch {
            throw StoreError.corrupt(id: id, file: .meetingJSON, reason: Self.describe(error))
        }
        if let version = header.schemaVersion, version > StoreCoding.schemaVersion {
            throw StoreError.unsupportedSchemaVersion(id: id, found: version, supported: StoreCoding.schemaVersion)
        }
        if let version = header.schemaVersion, version < 1 {
            throw StoreError.corrupt(id: id, file: .meetingJSON, reason: "schemaVersion \(version) is not valid")
        }
        let stored: StoredMeeting
        do {
            stored = try decoder.decode(StoredMeeting.self, from: data)
        } catch {
            throw StoreError.corrupt(id: id, file: .meetingJSON, reason: Self.describe(error))
        }
        guard stored.meeting.id == id else {
            throw StoreError.idMismatch(folder: id, file: stored.meeting.id)
        }
        return stored.meeting
    }

    /// Lists every meeting in the root.
    ///
    /// Hidden entries and plain files are ignored. A folder whose `meeting.json`
    /// is missing, corrupt or too new is reported in `problems`, never dropped
    /// silently. A root that does not exist yet lists as empty.
    /// - Returns: Meetings newest first (ties by id, descending) and problems.
    /// - Throws: `StoreError.rootNotDirectory`, `StoreError.rootUnreadable`.
    public func list() throws -> MeetingListing {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) else {
            return MeetingListing(meetings: [], problems: [])
        }
        guard isDir.boolValue else { throw StoreError.rootNotDirectory(root.path) }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        } catch {
            throw StoreError.rootUnreadable(path: root.path, reason: error.localizedDescription)
        }
        var meetings: [Meeting] = []
        var problems: [StoreProblem] = []
        for entry in entries where isDirectory(entry) {
            let name = entry.lastPathComponent
            do {
                meetings.append(try load(id: name))
            } catch let error as StoreError {
                problems.append(StoreProblem(folderName: name, error: error))
            }
        }
        meetings.sort { a, b in
            a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id > b.id
        }
        problems.sort { $0.folderName < $1.folderName }
        return MeetingListing(meetings: meetings, problems: problems)
    }

    // MARK: - Transcript, notes, summary

    /// Writes `transcript.json`. `transcript.md` is written with `writeText`.
    /// - Parameters:
    ///   - segments: The merged transcript.
    ///   - id: The meeting id.
    /// - Throws: `StoreError.notFound`, `StoreError.invalidID`, `StoreError.writeFailed`.
    public func saveTranscript(_ segments: [TranscriptSegment], id: String) throws {
        try writeJSON(segments, to: .transcriptJSON, id: id)
    }

    /// Reads `transcript.json`.
    /// - Parameter id: The meeting id.
    /// - Returns: The segments, or `nil` if the meeting has no transcript yet.
    /// - Throws: `StoreError.notFound` (no meeting), `StoreError.corrupt`, `StoreError.invalidID`.
    public func loadTranscript(id: String) throws -> [TranscriptSegment]? {
        try readJSON([TranscriptSegment].self, from: .transcriptJSON, id: id)
    }

    /// Writes `notes.json` (the source of truth) and then `notes.md`.
    ///
    /// The two writes are each atomic but not atomic as a pair: if the second
    /// fails, `notes.json` is already new and the error says `notes.md` failed.
    /// - Parameters:
    ///   - lines: The note lines and Marks.
    ///   - markdown: The rendering for `notes.md`.
    ///   - id: The meeting id.
    /// - Throws: `StoreError.notFound`, `StoreError.invalidID`, `StoreError.writeFailed`.
    public func saveNotes(_ lines: [NoteLine], markdown: String, id: String) throws {
        try writeJSON(lines, to: .notesJSON, id: id)
        try writeText(markdown, to: .notesMarkdown, id: id)
    }

    /// Reads `notes.json`.
    /// - Parameter id: The meeting id.
    /// - Returns: The note lines, or `nil` if none were saved.
    /// - Throws: `StoreError.notFound` (no meeting), `StoreError.corrupt`, `StoreError.invalidID`.
    public func loadNotes(id: String) throws -> [NoteLine]? {
        try readJSON([NoteLine].self, from: .notesJSON, id: id)
    }

    /// Writes `summary.json` (the source of truth) and then `summary.md`.
    /// Same pairing caveat as `saveNotes`.
    /// - Parameters:
    ///   - summary: The structured summary.
    ///   - markdown: The rendering for `summary.md`.
    ///   - id: The meeting id.
    /// - Throws: `StoreError.notFound`, `StoreError.invalidID`, `StoreError.writeFailed`.
    public func saveSummary(_ summary: Summary, markdown: String, id: String) throws {
        try writeJSON(summary, to: .summaryJSON, id: id)
        try writeText(markdown, to: .summaryMarkdown, id: id)
    }

    /// Reads `summary.json`.
    /// - Parameter id: The meeting id.
    /// - Returns: The summary, or `nil` if the meeting has not been summarised.
    /// - Throws: `StoreError.notFound` (no meeting), `StoreError.corrupt`, `StoreError.invalidID`.
    public func loadSummary(id: String) throws -> Summary? {
        try readJSON(Summary.self, from: .summaryJSON, id: id)
    }

    /// Atomically writes UTF-8 text to one of the Markdown files.
    /// - Parameters:
    ///   - text: The file's full content.
    ///   - file: `.notesMarkdown`, `.transcriptMarkdown` or `.summaryMarkdown`.
    ///   - id: The meeting id.
    /// - Throws: `StoreError.notTextFile` for JSON or audio files (they have typed
    ///   save methods), `StoreError.notFound`, `StoreError.invalidID`, `StoreError.writeFailed`.
    public func writeText(_ text: String, to file: MeetingFile, id: String) throws {
        let folder = try existingFolder(id)
        guard file.isMarkdown else { throw StoreError.notTextFile(file) }
        try atomicWrite(Data(text.utf8), to: folder.appendingPathComponent(file.fileName), id: id, file: file)
    }

    // MARK: - Trash

    /// Moves a meeting's whole folder to the Trash. Never deletes.
    /// - Parameter id: The meeting id.
    /// - Throws: `StoreError.notFound`, `StoreError.invalidID`, and
    ///   `StoreError.trashUnavailable` when the Trash refuses (the folder stays).
    public func moveToTrash(id: String) throws {
        let folder = try existingFolder(id)
        do {
            _ = try trashCan.trash(folder)
        } catch {
            throw StoreError.trashUnavailable(id: id, reason: Self.describe(error))
        }
    }

    // MARK: - Helpers

    func writeJSON<T: Encodable>(_ value: T, to file: MeetingFile, id: String) throws {
        let folder = try existingFolder(id)
        let data: Data
        do {
            data = try StoreCoding.encoder().encode(value)
        } catch {
            throw StoreError.writeFailed(id: id, file: file, reason: Self.describe(error))
        }
        try atomicWrite(data, to: folder.appendingPathComponent(file.fileName), id: id, file: file)
    }

    func readJSON<T: Decodable>(_ type: T.Type, from file: MeetingFile, id: String) throws -> T? {
        let folder = try existingFolder(id)
        let fileURL = folder.appendingPathComponent(file.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try read(fileURL, id: id, file: file)
        do {
            return try StoreCoding.decoder().decode(type, from: data)
        } catch {
            throw StoreError.corrupt(id: id, file: file, reason: Self.describe(error))
        }
    }

    private func read(_ url: URL, id: String, file: MeetingFile) throws -> Data {
        do {
            return try Data(contentsOf: url)
        } catch {
            throw StoreError.corrupt(id: id, file: file, reason: error.localizedDescription)
        }
    }

    private func atomicWrite(_ data: Data, to url: URL, id: String, file: MeetingFile) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw StoreError.writeFailed(id: id, file: file, reason: error.localizedDescription)
        }
    }

    static func describe(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case .dataCorrupted(let c), .keyNotFound(_, let c), .typeMismatch(_, let c), .valueNotFound(_, let c):
                let path = c.codingPath.map(\.stringValue).joined(separator: ".")
                return path.isEmpty ? c.debugDescription : "\(path): \(c.debugDescription)"
            @unknown default:
                return String(describing: error)
            }
        }
        return String(describing: error)
    }
}
