import Foundation

/// What is saved for a recording that stopped on a failure.
///
/// Why: stopping such a recording used to save only the failed status, with
/// a length of 0, so the library showed no length for an hour of audio that
/// was on disk. The audio up to the failure is kept, so the meeting keeps its
/// recorded length too.
public enum FailedRecording {
    /// - Parameters:
    ///   - meeting: The meeting as it was while recording.
    ///   - recordedSeconds: The recorded time when the failure stopped it.
    ///   - reason: The reason shown on the meeting.
    /// - Returns: The meeting, unchanged except for status, duration and reason.
    ///   A length that is negative or not finite is saved as 0; processing
    ///   then takes the length from the transcript's end.
    public static func meeting(_ meeting: Meeting, recordedSeconds: Double, reason: String) -> Meeting {
        var m = meeting
        m.status = .failed
        m.duration = recordedSeconds.isFinite && recordedSeconds > 0 ? recordedSeconds : 0
        m.errorMessage = reason
        return m
    }
}
