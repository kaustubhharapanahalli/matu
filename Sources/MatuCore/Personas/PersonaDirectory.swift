import Foundation

// Operations that touch the persona book and many meetings at once.

/// Which meetings tag a persona.
public struct PersonaReferences: Hashable, Sendable {
    /// Meetings whose `speakers.json` names the persona, in id order.
    public var meetingIDs: [String]
    /// Meetings whose `speakers.json` could not be read, in id order. While
    /// any exist the persona cannot be deleted or merged, because those
    /// meetings might use it.
    public var unreadableMeetingIDs: [String]

    /// Creates a reference list.
    public init(meetingIDs: [String], unreadableMeetingIDs: [String]) {
        self.meetingIDs = meetingIDs
        self.unreadableMeetingIDs = unreadableMeetingIDs
    }
}

/// A meeting together with its speaker tags.
public struct TaggedMeeting: Hashable, Sendable {
    /// The meeting's metadata.
    public var meeting: Meeting
    /// Its speaker tags, from `speakers.json`.
    public var assignments: SpeakerAssignments

    /// Creates a tagged meeting.
    public init(meeting: Meeting, assignments: SpeakerAssignments) {
        self.meeting = meeting
        self.assignments = assignments
    }
}

/// The persona book plus every meeting's speaker tags.
///
/// Every change that rewrites tags also re-renders that meeting's
/// `transcript.md`, so the Markdown always shows current names. Meeting files
/// are written before `personas.json`: if a write fails part way, no meeting
/// is left naming a persona the book no longer has.
public struct PersonaDirectory: Sendable {
    /// The meetings folder; `personas.json` lives in its root.
    public let store: MeetingStore
    /// Time zone for the date line of re-rendered `transcript.md` files.
    public let timeZone: TimeZone

    /// - Parameters:
    ///   - store: The meetings folder.
    ///   - timeZone: Time zone for re-rendered `transcript.md` files.
    public init(store: MeetingStore, timeZone: TimeZone = .current) {
        self.store = store
        self.timeZone = timeZone
    }

    var personaStore: PersonaStore { PersonaStore(root: store.root) }

    /// The meetings that tag `id`.
    /// - Throws: Store errors from listing the meetings folder.
    public func references(to id: String) throws -> PersonaReferences {
        var used: [String] = [], unreadable: [String] = []
        for meeting in try store.list().meetings {
            do {
                if let a = try store.loadSpeakerAssignments(id: meeting.id), a.personaIDs.contains(id) {
                    used.append(meeting.id)
                }
            } catch {
                unreadable.append(meeting.id)
            }
        }
        return PersonaReferences(meetingIDs: used.sorted(), unreadableMeetingIDs: unreadable.sorted())
    }

    /// Deletes a persona, removing its tags from every meeting.
    /// - Parameters:
    ///   - id: The persona.
    ///   - confirmedMeetingCount: How many meetings the user was told use it.
    ///     It must equal the current count, so a confirmation shown before
    ///     another meeting was tagged cannot delete more than was shown.
    /// - Returns: The saved book.
    /// - Throws: ``PersonaError/cannotRemoveMe``, ``PersonaError/unknownPersona(id:)``,
    ///   ``PersonaError/unreadableAssignments(meetingIDs:)``,
    ///   ``PersonaError/referenced(id:meetingIDs:confirmed:)``, or a write error.
    @discardableResult
    public func delete(_ id: String, confirmedMeetingCount: Int) throws -> PersonaBook {
        var book = try personaStore.load()
        guard id != Persona.meID else { throw PersonaError.cannotRemoveMe }
        guard book.persona(id) != nil else { throw PersonaError.unknownPersona(id: id) }
        let refs = try references(to: id)
        guard refs.unreadableMeetingIDs.isEmpty else {
            throw PersonaError.unreadableAssignments(meetingIDs: refs.unreadableMeetingIDs)
        }
        guard refs.meetingIDs.count == confirmedMeetingCount else {
            throw PersonaError.referenced(id: id, meetingIDs: refs.meetingIDs, confirmed: confirmedMeetingCount)
        }
        try book.remove(id)
        try rewrite(refs.meetingIDs, book: book) { $0.replacePersona(id, with: nil) }
        try personaStore.save(book)
        return book
    }

    /// Merges `source` into `target`: every tag of `source` becomes `target`,
    /// compatible voice samples move across, and `source` is deleted.
    /// - Returns: The saved book.
    /// - Throws: ``PersonaError/mergeIntoSelf(id:)``, ``PersonaError/cannotRemoveMe``
    ///   (Me cannot be the source), ``PersonaError/unknownPersona(id:)``,
    ///   ``PersonaError/unreadableAssignments(meetingIDs:)``, or a write error.
    @discardableResult
    public func merge(_ source: String, into target: String) throws -> PersonaBook {
        guard source != target else { throw PersonaError.mergeIntoSelf(id: source) }
        guard source != Persona.meID else { throw PersonaError.cannotRemoveMe }
        var book = try personaStore.load()
        guard let from = book.persona(source) else { throw PersonaError.unknownPersona(id: source) }
        guard var into = book.persona(target) else { throw PersonaError.unknownPersona(id: target) }
        let refs = try references(to: source)
        guard refs.unreadableMeetingIDs.isEmpty else {
            throw PersonaError.unreadableAssignments(meetingIDs: refs.unreadableMeetingIDs)
        }
        for sample in from.voiceSamples {
            if let merged = try? VoiceEnrolment.enrol(sample, into: into) { into = merged }
        }
        book.replace(into)
        try book.remove(source)
        try rewrite(refs.meetingIDs, book: book) { $0.replacePersona(source, with: target) }
        try personaStore.save(book)
        return book
    }

    /// Validates and saves one meeting's tags, then re-renders its `transcript.md`.
    ///
    /// With `enrolVoices`, the voices of tagged lines also become voice
    /// samples of their personas (``VoiceEnrolment/enrolMeeting(_:transcript:assignments:voices:book:)``); `personas.json` is written after the meeting's files.
    /// - Parameters:
    ///   - assignments: The tags.
    ///   - meetingID: The meeting.
    ///   - enrolVoices: `true` when voice recognition is on.
    /// - Returns: Voices that could not be enrolled; the tags are saved regardless.
    /// - Throws: ``PersonaError/noTranscript(meetingID:)``, the first problem
    ///   ``SpeakerAttribution/validate()`` finds (an unknown persona, or a
    ///   line outside or moved within the transcript), or a store error.
    ///   Nothing is written when it throws before saving `speakers.json`.
    @discardableResult
    public func saveAssignments(_ assignments: SpeakerAssignments, meetingID: String,
                                enrolVoices: Bool = false) throws -> [VoiceEnrolmentProblem] {
        let meeting = try store.load(id: meetingID)
        guard let transcript = try store.loadTranscript(id: meetingID) else {
            throw PersonaError.noTranscript(meetingID: meetingID)
        }
        let book = try personaStore.load()
        try SpeakerAttribution(transcript: transcript, assignments: assignments, book: book,
                               baseNames: MeetingTranscript.baseNames(meeting)).validate()
        var problems: [VoiceEnrolmentProblem] = []
        var voices: MeetingVoices?
        do { voices = try store.loadVoices(id: meetingID) } catch {
            if enrolVoices { problems.append(.unreadableVoices(String(describing: error))) }
        }
        try store.saveSpeakerAssignments(assignments, id: meetingID)
        try render(meeting, transcript, assignments, book, voices: voices)
        if enrolVoices, voices != nil {
            let enrolled = VoiceEnrolment.enrolMeeting(meetingID, transcript: transcript, assignments: assignments,
                                                       voices: voices, book: book)
            problems += enrolled.problems
            if enrolled.book != book { try personaStore.save(enrolled.book) }
        } else if !enrolVoices {
            // Removing a sample whose tag is gone needs no voice model.
            let pruned = VoiceEnrolment.pruneMeeting(meetingID, transcript: transcript, assignments: assignments,
                                                     voices: voices, book: book)
            if pruned != book { try personaStore.save(pruned) }
        }
        return problems
    }

    /// Every readable meeting that has speaker tags, newest first; used by
    /// ``TagSuggester``. Meetings whose tags cannot be read are skipped.
    public func history() throws -> [TaggedMeeting] {
        try store.list().meetings.compactMap { m in
            guard let a = try? store.loadSpeakerAssignments(id: m.id), !a.isEmpty else { return nil }
            return TaggedMeeting(meeting: m, assignments: a)
        }
    }

    private func rewrite(_ ids: [String], book: PersonaBook, _ change: (inout SpeakerAssignments) -> Void) throws {
        for id in ids {
            guard var a = try store.loadSpeakerAssignments(id: id) else { continue }
            change(&a)
            try store.saveSpeakerAssignments(a, id: id)
            if let transcript = try store.loadTranscript(id: id) {
                try render(try store.load(id: id), transcript, a, book, voices: try? store.loadVoices(id: id))
            }
        }
    }

    private func render(_ meeting: Meeting, _ transcript: [TranscriptSegment], _ a: SpeakerAssignments,
                        _ book: PersonaBook, voices: MeetingVoices?) throws {
        try store.writeText(MeetingTranscript.markdown(meeting: meeting, transcript: transcript, assignments: a,
                                                       book: book, voices: voices, timeZone: timeZone),
                            to: .transcriptMarkdown, id: meeting.id)
    }
}
