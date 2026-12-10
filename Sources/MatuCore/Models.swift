import Foundation

/// Who produced a stretch of speech.
///
/// Speaker identity comes from *which track* the audio was recorded on, not from
/// a diarization model: in a call the microphone is you and the system audio is
/// everyone else. In an in-person meeting a single microphone hears the whole
/// room, so it is labelled `.room`.
public enum Speaker: String, Codable, Sendable, CaseIterable {
    /// The microphone in a call: the user.
    case me
    /// The call's system audio: everyone else.
    case others
    /// The one microphone of an in-person meeting.
    case room

    /// The track's display name.
    public var label: String {
        switch self {
        case .me: return "Me"
        case .others: return "Others"
        case .room: return "Room"
        }
    }
}

/// One recognised utterance, timed relative to the start of the meeting.
public struct TranscriptSegment: Codable, Hashable, Sendable {
    /// Seconds from the start of the meeting.
    public var start: Double
    /// Seconds from the start of the meeting.
    public var end: Double
    /// The track the speech was heard on.
    public var speaker: Speaker
    /// The recognised text.
    public var text: String

    /// Creates a segment.
    public init(start: Double, end: Double, speaker: Speaker, text: String) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
    }
}

/// How a meeting was captured.
public enum CaptureMode: String, Codable, Sendable, CaseIterable {
    /// Microphone + system audio (Zoom, Meet, Teams…).
    case call
    /// Microphone only (in-person meeting).
    case inPerson
    /// An audio or video file imported from disk.
    case imported

    /// The mode's display name.
    public var label: String {
        switch self {
        case .call: return "Online call"
        case .inPerson: return "In person"
        case .imported: return "Imported"
        }
    }
}

/// Where a meeting is in the record → transcribe → summarise pipeline.
public enum MeetingStatus: String, Codable, Sendable {
    /// Audio is being captured.
    case recording
    /// Speech is being turned into text.
    case transcribing
    /// The transcript is saved; the summary waits for the moment and the
    /// free memory set in Settings (``SummarySchedule``). Not an interrupted
    /// run: it survives a quit and is summarised when the schedule allows.
    case waitingToSummarize
    /// The model is writing the summary.
    case summarizing
    /// The pipeline has finished.
    case ready
    /// A step failed; `errorMessage` says why.
    case failed
}

/// Metadata stored as `meeting.json` in each meeting's folder.
public struct Meeting: Codable, Identifiable, Hashable, Sendable {
    /// The meeting's id, also the name of its folder (see `makeID(date:)`).
    public var id: String
    /// The meeting's title.
    public var title: String
    /// When the meeting was created.
    public var createdAt: Date
    /// Recorded length, in seconds.
    public var duration: Double
    /// How the meeting was captured.
    public var mode: CaptureMode
    /// Where the meeting is in the pipeline.
    public var status: MeetingStatus
    /// Why the pipeline stopped; `nil` when nothing failed.
    public var errorMessage: String?
    /// Model that produced the current summary, for provenance.
    public var summaryModel: String?
    /// Free-form labels. The MCP server returns them with the meeting.
    public var tags: [String]
    /// Summary template chosen for this meeting (`SummaryTemplate.id`).
    /// `nil` means the user's default template. Optional so files written
    /// before it existed still load.
    public var templateID: String?
    /// Other attendees, from the matched calendar event. `nil` when unknown.
    public var attendees: [String]?
    /// The matched calendar event's id, for provenance. `nil` when none.
    public var calendarEventID: String?
    /// Who the user said was there ("Who was here?"), as persona ids, the
    /// user (`me`) first when they were there. `nil` until the user answers;
    /// skipping the question leaves it `nil`. See ``Roster``.
    public var present: [String]?

    /// Creates a meeting. By default it gets a new id from `makeID(date:)`,
    /// starts in `.recording`, and has no template, attendees or calendar event.
    public init(
        id: String = Meeting.makeID(),
        title: String,
        createdAt: Date = Date(),
        duration: Double = 0,
        mode: CaptureMode,
        status: MeetingStatus = .recording,
        errorMessage: String? = nil,
        summaryModel: String? = nil,
        tags: [String] = [],
        templateID: String? = nil,
        attendees: [String]? = nil,
        calendarEventID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.mode = mode
        self.status = status
        self.errorMessage = errorMessage
        self.summaryModel = summaryModel
        self.tags = tags
        self.templateID = templateID
        self.attendees = attendees
        self.calendarEventID = calendarEventID
    }

    /// Sortable, filesystem-safe ID such as `2026-11-30_142803_a1b2`.
    public static func makeID(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        return "\(f.string(from: date))_\(suffix)"
    }

    /// A title for a new meeting: "Call — " for a call, "Meeting — " otherwise,
    /// then `date` with a medium date and short time in the current locale.
    public static func defaultTitle(for date: Date, mode: CaptureMode) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return "\(mode == .call ? "Call" : "Meeting") — \(f.string(from: date))"
    }

    /// Whether `title` is one Matu gave by itself rather than the user or the
    /// calendar: "Meeting", "Call", "<App> call" (one capitalised app name
    /// before " call"), or `defaultTitle(for:mode:)`'s "Meeting — …" / "Call — …".
    static func isPlaceholderTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t == "Meeting" || t == "Call" || t.hasPrefix("Meeting — ") || t.hasPrefix("Call — ") { return true }
        guard t.hasSuffix(" call") else { return false }
        let app = t.dropLast(" call".count).split(separator: " ")
        return !app.isEmpty && app.count <= 3 && app.allSatisfy { $0.first?.isUppercase == true }
    }

    /// The title a meeting should have once a summary is saved.
    ///
    /// The model's title replaces only a placeholder (see `isPlaceholderTitle`),
    /// on every summary including "Summarise again", and never for a calendar
    /// meeting. Why: a meeting left as "Zoom call" by an earlier version should
    /// get a real title when summarised again, while a title the user typed is
    /// not a placeholder and so is never replaced. A calendar title is the one
    /// attendees recognise.
    /// - Parameters:
    ///   - meeting: The meeting as it is now.
    ///   - generated: The summary's `title`; blank keeps the current title.
    /// - Returns: The title to keep.
    public static func titleAfterSummary(_ meeting: Meeting, generated: String) -> String {
        let g = generated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard meeting.calendarEventID == nil, !g.isEmpty,
              isPlaceholderTitle(meeting.title) else { return meeting.title }
        return g
    }
}
