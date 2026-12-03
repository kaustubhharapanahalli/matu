import Foundation

/// The files that can live in a meeting's folder, `<root>/<meeting id>/`.
///
/// The folder format is a public contract: other tools read these
/// files directly, so names never change without a `schemaVersion` bump.
public enum MeetingFile: String, CaseIterable, Sendable, Codable {
    case meetingJSON
    case micAudio
    case systemAudio
    case notesMarkdown
    case notesJSON
    case transcriptJSON
    case transcriptMarkdown
    case summaryJSON
    case summaryMarkdown
    /// Speaker tags: which persona spoke on each track or line.
    case speakersJSON
    /// Voice turns and embeddings from on-device diarisation.
    case voicesJSON

    /// The file's name inside the meeting folder, e.g. `transcript.json`.
    public var fileName: String {
        switch self {
        case .meetingJSON: return "meeting.json"
        case .micAudio: return "mic.caf"
        case .systemAudio: return "system.caf"
        case .notesMarkdown: return "notes.md"
        case .notesJSON: return "notes.json"
        case .transcriptJSON: return "transcript.json"
        case .transcriptMarkdown: return "transcript.md"
        case .summaryJSON: return "summary.json"
        case .summaryMarkdown: return "summary.md"
        case .speakersJSON: return "speakers.json"
        case .voicesJSON: return "voices.json"
        }
    }

    /// `true` for the Markdown renderings, the only files `writeText` may write.
    public var isMarkdown: Bool {
        switch self {
        case .notesMarkdown, .transcriptMarkdown, .summaryMarkdown: return true
        default: return false
        }
    }
}

/// Errors thrown by `MeetingStore`. Every failure is typed; nothing falls back.
public enum StoreError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The id is empty, hidden, or could address a path outside the root.
    case invalidID(String)
    /// `create` was called for an id whose folder already exists.
    case alreadyExists(id: String)
    /// No folder, or no `meeting.json`, for this id.
    case notFound(id: String)
    /// `meeting.json` was written by a newer version of the format.
    case unsupportedSchemaVersion(id: String, found: Int, supported: Int)
    /// A file exists but could not be read or decoded.
    case corrupt(id: String, file: MeetingFile, reason: String)
    /// `meeting.json` names a different id than the folder it is in.
    case idMismatch(folder: String, file: String)
    /// Writing a file failed; the previous version of the file is untouched.
    case writeFailed(id: String, file: MeetingFile, reason: String)
    /// `writeText` was asked to write a structured or audio file.
    case notTextFile(MeetingFile)
    /// The Trash could not take the folder. Nothing was deleted.
    case trashUnavailable(id: String, reason: String)
    /// The store root exists but is not a directory.
    case rootNotDirectory(String)
    /// The store root could not be read or created.
    case rootUnreadable(path: String, reason: String)

    /// A sentence for the user saying what went wrong.
    public var description: String {
        switch self {
        case .invalidID(let id):
            return "Invalid meeting id \"\(id)\": ids may not be empty, start with \".\", or contain \"/\", \"..\" or NUL."
        case .alreadyExists(let id):
            return "A meeting with id \(id) already exists."
        case .notFound(let id):
            return "No meeting with id \(id) (missing folder or meeting.json)."
        case .unsupportedSchemaVersion(let id, let found, let supported):
            return "Meeting \(id) uses schemaVersion \(found), newer than this app supports (\(supported)). Update Matu to open it."
        case .corrupt(let id, let file, let reason):
            return "\(file.fileName) of meeting \(id) could not be read: \(reason)"
        case .idMismatch(let folder, let file):
            return "Folder \(folder) contains meeting.json for id \(file)."
        case .writeFailed(let id, let file, let reason):
            return "Could not write \(file.fileName) of meeting \(id): \(reason). The previous file is unchanged."
        case .notTextFile(let file):
            return "\(file.fileName) is not a Markdown file; use the typed save method."
        case .trashUnavailable(let id, let reason):
            return "Could not move meeting \(id) to the Trash: \(reason). Nothing was deleted."
        case .rootNotDirectory(let path):
            return "The meetings folder \(path) is not a folder."
        case .rootUnreadable(let path, let reason):
            return "The meetings folder \(path) could not be read: \(reason)"
        }
    }
}

/// A folder in the root that `list()` could not turn into a `Meeting`.
public struct StoreProblem: Hashable, Sendable {
    /// The folder's name (normally the meeting id).
    public var folderName: String
    /// Why it could not be listed.
    public var error: StoreError

    /// Creates a problem.
    public init(folderName: String, error: StoreError) {
        self.folderName = folderName
        self.error = error
    }
}

/// The result of `MeetingStore.list()`: readable meetings, and the folders
/// that were not readable. A corrupt meeting is reported, never hidden.
public struct MeetingListing: Hashable, Sendable {
    /// Readable meetings, newest `createdAt` first; ties by id, descending.
    public var meetings: [Meeting]
    /// Unreadable folders, in folder-name order.
    public var problems: [StoreProblem]

    /// Creates a listing.
    public init(meetings: [Meeting], problems: [StoreProblem]) {
        self.meetings = meetings
        self.problems = problems
    }
}

/// Port: moves an item to the Trash. Injected so tests never touch the real one.
public protocol TrashCan: Sendable {
    /// Moves `item` to the Trash.
    /// - Parameter item: The file or folder to move.
    /// - Returns: Where the item now is, if known.
    /// - Throws: Any error when the Trash is unavailable. Implementations must
    ///   never delete as a fallback.
    func trash(_ item: URL) throws -> URL?
}

/// The real Trash, via `FileManager.trashItem(at:resultingItemURL:)`.
public struct FinderTrash: TrashCan {
    /// Creates the real Trash.
    public init() {}

    /// Moves `item` to the Trash with `FileManager`; see `TrashCan.trash(_:)`.
    public func trash(_ item: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &resulting)
        return resulting as URL?
    }
}
