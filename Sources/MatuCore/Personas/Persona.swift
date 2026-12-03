import Foundation

/// A person the user meets: someone whose speech can be tagged in a meeting.
///
/// Personas live in one file, `personas.json`, in the meetings folder (see
/// ``PersonaStore``). A meeting refers to personas by ``id`` only, so renaming
/// a persona renames it everywhere.
///
/// ```swift
/// var book = PersonaBook()
/// let priya = try book.add(name: "Priya Raman", role: "advisor", now: Date())
/// ```
public struct Persona: Codable, Hashable, Sendable, Identifiable {
    /// The id of the built-in persona for the user. It always exists and
    /// cannot be deleted; its name can be changed.
    public static let meID = "me"
    /// The name the built-in user persona starts with.
    public static let defaultMeName = "Me"

    /// Stable, never reused. `me` for the user; `p-` and 8 hex digits otherwise.
    public var id: String
    /// The name shown in transcripts and summaries. Never blank.
    public var name: String
    /// How the person relates to the user ("advisor", "co-author"). Optional.
    public var role: String?
    /// Free notes about the person. Optional; never sent to the model.
    public var notes: String?
    /// When the persona was added.
    public var createdAt: Date
    /// When the persona was last changed.
    public var updatedAt: Date
    /// Voice embeddings collected from lines the user tagged, while voice
    /// recognition is on (``VoiceEnrolment``).
    public var voiceSamples: [VoiceSample]

    /// - Parameters:
    ///   - id: The persona's id.
    ///   - name: Display name.
    ///   - role: Relationship to the user, if any.
    ///   - notes: Free notes, if any.
    ///   - createdAt: When it was created.
    ///   - updatedAt: When it last changed; defaults to `createdAt`.
    ///   - voiceSamples: Enrolled voice embeddings.
    public init(id: String, name: String, role: String? = nil, notes: String? = nil,
                createdAt: Date, updatedAt: Date? = nil, voiceSamples: [VoiceSample] = []) {
        self.id = id
        self.name = name
        self.role = role
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.voiceSamples = voiceSamples
    }

    /// `true` for the built-in user persona.
    public var isMe: Bool { id == Self.meID }

    /// The built-in user persona as first created.
    public static var defaultMe: Persona {
        Persona(id: meID, name: defaultMeName, createdAt: Date(timeIntervalSince1970: 0))
    }

    /// A new persona id: `p-` and 8 lower-case hex digits from a UUID.
    public static func makeID() -> String {
        "p-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, role, notes, createdAt, updatedAt, voiceSamples
    }

    /// Tolerant where a default exists, strict otherwise: `id` and `name` are
    /// required; missing dates read as 1970-01-01; a missing `voiceSamples`
    /// is empty; unknown keys are ignored; a known key of the wrong type throws.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        let epoch = Date(timeIntervalSince1970: 0)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? epoch
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        voiceSamples = try c.decodeIfPresent([VoiceSample].self, forKey: .voiceSamples) ?? []
    }

    /// Writes optional fields only when set, so a file without voice
    /// samples stays small and readable.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(role, forKey: .role)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        if !voiceSamples.isEmpty { try c.encode(voiceSamples, forKey: .voiceSamples) }
    }
}

/// Errors editing personas, reading `personas.json`, or tagging speakers.
public enum PersonaError: Error, Hashable, Sendable, CustomStringConvertible {
    /// A persona name was blank.
    case emptyName
    /// Another persona already has this name (ignoring case and accents).
    case duplicateName(String)
    /// No persona has this id.
    case unknownPersona(id: String)
    /// The built-in user persona cannot be deleted or merged away.
    case cannotRemoveMe
    /// A persona cannot be merged into itself.
    case mergeIntoSelf(id: String)
    /// Deleting would leave meetings tagged with the persona, and the caller
    /// did not confirm that number of meetings.
    case referenced(id: String, meetingIDs: [String], confirmed: Int?)
    /// Some meetings' `speakers.json` could not be read, so the references to
    /// a persona cannot be counted. Nothing was changed.
    case unreadableAssignments(meetingIDs: [String])
    /// A line tag points outside the transcript.
    case lineOutOfRange(index: Int, count: Int)
    /// A line tag was made for a different transcript (it was transcribed again).
    case lineMoved(index: Int, taggedStart: Double, actualStart: Double)
    /// The meeting has no transcript, so lines cannot be tagged.
    case noTranscript(meetingID: String)
    /// `personas.json` exists but could not be read or decoded. It is left untouched.
    case corrupt(path: String, reason: String)
    /// `personas.json` or `speakers.json` was written by a newer Matu.
    case unsupportedSchemaVersion(file: String, found: Int, supported: Int)
    /// Writing `personas.json` failed; the previous file is unchanged.
    case writeFailed(path: String, reason: String)

    /// A sentence for the user saying what went wrong and what to do.
    public var description: String {
        switch self {
        case .emptyName:
            return "Give the person a name."
        case .duplicateName(let n):
            return "There is already a person called “\(n)”. Use that one, or choose another name."
        case .unknownPersona(let id):
            return "No person with id \(id) is in personas.json. Tag the speaker again, or restore personas.json."
        case .cannotRemoveMe:
            return "The person for you (Me) cannot be deleted or merged away; rename it instead."
        case .mergeIntoSelf:
            return "Choose two different people to merge."
        case .referenced(_, let ids, _):
            return "This person is tagged in \(ids.count) meeting\(ids.count == 1 ? "" : "s"). Confirm to remove those tags and delete them."
        case .unreadableAssignments(let ids):
            return "The speaker tags of \(ids.count) meeting\(ids.count == 1 ? "" : "s") (\(ids.joined(separator: ", "))) could not be read, so nothing was changed."
        case .lineOutOfRange(let i, let n):
            return "A line tag points at line \(i + 1), but the transcript has \(n) line\(n == 1 ? "" : "s")."
        case .lineMoved(let i, _, _):
            return "The tag on line \(i + 1) was made for an earlier transcript. Clear the line tags that no longer match and tag again."
        case .noTranscript(let id):
            return "Meeting \(id) has no transcript yet, so its lines cannot be tagged."
        case .corrupt(let p, let r):
            return "\(p) could not be read (\(r)). It is left as it is; fix it or move it away."
        case .unsupportedSchemaVersion(let f, let found, let supported):
            return "\(f) uses schemaVersion \(found), newer than this Matu supports (\(supported)). Update Matu."
        case .writeFailed(let p, let r):
            return "Could not write \(p): \(r). The previous file is unchanged."
        }
    }
}

/// All personas: the content of `personas.json`.
///
/// Always holds the built-in user persona (``Persona/meID``). Edits are pure
/// functions of their inputs: the time and new ids are passed in, so tests
/// and saves are deterministic.
public struct PersonaBook: Hashable, Sendable {
    /// The `personas.json` format this code writes and the newest it reads.
    public static let schemaVersion = 1

    /// Every persona: the user first, then by name (ignoring case), then id.
    public private(set) var personas: [Persona]

    /// - Parameter personas: Personas to start with. The user persona is
    ///   added if missing; order is normalised.
    public init(personas: [Persona] = []) {
        self.personas = Self.normalised(personas)
    }

    /// The user's own persona.
    public var me: Persona { personas.first { $0.isMe } ?? .defaultMe }

    /// The persona with `id`, if any.
    public func persona(_ id: String) -> Persona? { personas.first { $0.id == id } }

    /// The persona whose name matches `name`, ignoring case, accents and
    /// surrounding or repeated spaces.
    public func persona(named name: String) -> Persona? {
        let key = Self.nameKey(name)
        guard !key.isEmpty else { return nil }
        return personas.first { Self.nameKey($0.name) == key }
    }

    /// Adds a persona.
    /// - Parameters:
    ///   - name: Display name; trimmed.
    ///   - role: Relationship to the user; blank means none.
    ///   - notes: Free notes; blank means none.
    ///   - now: Creation time.
    ///   - id: The new id; defaults to ``Persona/makeID()``. Tests pass one.
    /// - Returns: The new persona.
    /// - Throws: ``PersonaError/emptyName``, ``PersonaError/duplicateName(_:)``.
    @discardableResult
    public mutating func add(name: String, role: String? = nil, notes: String? = nil,
                             now: Date, id: String = Persona.makeID()) throws -> Persona {
        let clean = try validName(name, excluding: nil)
        var newID = id
        while persona(newID) != nil || newID == Persona.meID { newID = Persona.makeID() }
        let p = Persona(id: newID, name: clean, role: Self.blankToNil(role), notes: Self.blankToNil(notes),
                        createdAt: now)
        personas = Self.normalised(personas + [p])
        return p
    }

    /// Changes a persona's name, role and notes.
    /// - Parameters:
    ///   - id: The persona.
    ///   - name: New name; trimmed.
    ///   - role: New role; blank removes it.
    ///   - notes: New notes; blank removes them.
    ///   - now: Becomes `updatedAt` when something changed.
    /// - Returns: The persona as saved.
    /// - Throws: ``PersonaError/unknownPersona(id:)``, ``PersonaError/emptyName``,
    ///   ``PersonaError/duplicateName(_:)``.
    @discardableResult
    public mutating func update(_ id: String, name: String, role: String?, notes: String?,
                                now: Date) throws -> Persona {
        guard var p = persona(id) else { throw PersonaError.unknownPersona(id: id) }
        let clean = try validName(name, excluding: id)
        let next = (clean, Self.blankToNil(role), Self.blankToNil(notes))
        if (p.name, p.role, p.notes) != next {
            (p.name, p.role, p.notes) = next
            p.updatedAt = now
        }
        replace(p)
        return p
    }

    /// Replaces the stored persona with the same id. Internal: callers go
    /// through the validated edits.
    mutating func replace(_ p: Persona) {
        personas = Self.normalised(personas.filter { $0.id != p.id } + [p])
    }

    /// Removes a persona from the book only. Meetings are not touched; use
    /// ``PersonaDirectory/delete(_:confirmedMeetingCount:)`` for that.
    /// - Throws: ``PersonaError/cannotRemoveMe``, ``PersonaError/unknownPersona(id:)``.
    mutating func remove(_ id: String) throws {
        guard id != Persona.meID else { throw PersonaError.cannotRemoveMe }
        guard persona(id) != nil else { throw PersonaError.unknownPersona(id: id) }
        personas.removeAll { $0.id == id }
    }

    // MARK: - Helpers

    private func validName(_ name: String, excluding id: String?) throws -> String {
        let clean = Self.oneLine(name)
        guard !clean.isEmpty else { throw PersonaError.emptyName }
        if let other = persona(named: clean), other.id != id { throw PersonaError.duplicateName(other.name) }
        return clean
    }

    static func normalised(_ list: [Persona]) -> [Persona] {
        var seen = Set<String>()
        var unique: [Persona] = []
        // Last one wins, so `replace` can append.
        for p in list.reversed() where seen.insert(p.id).inserted { unique.append(p) }
        if !seen.contains(Persona.meID) { unique.append(.defaultMe) }
        return unique.sorted { a, b in
            if a.isMe != b.isMe { return a.isMe }
            let ka = nameKey(a.name), kb = nameKey(b.name)
            return ka != kb ? ka < kb : a.id < b.id
        }
    }

    /// The comparison key for names: one-line, lower-case, accents removed.
    static func nameKey(_ s: String) -> String {
        oneLine(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    static func blankToNil(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
