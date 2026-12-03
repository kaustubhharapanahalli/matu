import Foundation

// Audio retention for the pipeline block. Built only
// on MeetingStore's public API.

extension MeetingStore {
    /// The audio files a meeting folder may hold.
    public static let audioFiles: [MeetingFile] = [.micAudio, .systemAudio]

    /// Deletes a meeting's audio files (`mic.caf`, `system.caf`) and nothing
    /// else. The files are removed, not moved to the Trash: this is the
    /// "keep audio for N days" setting at work, not a user deleting a meeting.
    ///
    /// - Parameter id: The meeting.
    /// - Returns: The audio files that were deleted, in ``audioFiles`` order;
    ///   `[]` when there was none.
    /// - Throws: `StoreError.notFound` when the meeting has no `meeting.json`,
    ///   `StoreError.invalidID`, or `StoreError.writeFailed` naming the file
    ///   that could not be removed (files removed before it stay removed).
    @discardableResult
    public func deleteAudio(id: String) throws -> [MeetingFile] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: try url(for: .meetingJSON, meetingID: id).path) else {
            throw StoreError.notFound(id: id)
        }
        var deleted: [MeetingFile] = []
        for file in Self.audioFiles {
            let path = try url(for: file, meetingID: id).path
            guard fm.fileExists(atPath: path) else { continue }
            do {
                try fm.removeItem(atPath: path)
            } catch {
                throw StoreError.writeFailed(id: id, file: file, reason: error.localizedDescription)
            }
            deleted.append(file)
        }
        return deleted
    }
}
