import Foundation

/// What the summary prompt needs from a tagged meeting: one name per line
/// and the list of participants.
public struct PromptSpeakers: Hashable, Sendable {
    /// Everyone who spoke, in order of first line.
    public let participants: [Participant]
    /// One name per segment, parallel to the segments the prompt is built from.
    public let names: [String]
    /// The user's name, as the owner rule calls them.
    public let meName: String

    /// - Parameters:
    ///   - participants: Everyone who spoke.
    ///   - names: One name per segment.
    ///   - meName: The user's name.
    public init(participants: [Participant], names: [String], meName: String) {
        self.participants = participants
        self.names = names
        self.meName = meName
    }

    /// The speakers of a tagged meeting.
    /// - Parameter attribution: Who said each line.
    /// - Returns: `nil` for a trivial attribution, so the prompt stays exactly
    ///   as it was before personas.
    public init?(_ attribution: SpeakerAttribution) {
        guard !attribution.isTrivial else { return nil }
        let me = attribution.participants.first { $0.personaID == Persona.meID }
        self.init(participants: attribution.participants, names: attribution.names,
                  meName: me?.name ?? Persona.defaultMeName)
    }

    /// One line per participant: `- Name (role)`, `- Name (the user)`, or
    /// `- Name (not identified)` for a track nobody was tagged on.
    public var participantsBlock: String {
        participants.map { p in
            var notes: [String] = []
            if let role = p.role { notes.append(PersonaBook.oneLine(role)) }
            if p.personaID == Persona.meID { notes.append("the user") }
            if p.personaID == nil { notes.append("not identified") }
            return notes.isEmpty ? "- \(p.name)" : "- \(p.name) (\(notes.joined(separator: "; ")))"
        }.joined(separator: "\n")
    }
}

/// Matches the owner the model wrote on an action item to a participant.
public enum OwnerResolver {
    /// The persona an owner name means.
    ///
    /// Matching ignores case, accents and extra spaces. In order: the full
    /// name of a participant with a persona; "Me" or the user's name; a first
    /// name that exactly one participant with a persona has.
    /// - Parameters:
    ///   - owner: The owner as written by the model.
    ///   - participants: The meeting's participants.
    ///   - meName: The user's name.
    /// - Returns: The persona id, or `nil` when nothing or more than one matches.
    public static func personaID(for owner: String, among participants: [Participant], meName: String) -> String? {
        let key = PersonaBook.nameKey(owner)
        guard !key.isEmpty else { return nil }
        let people = participants.filter { $0.personaID != nil }
        if let p = people.first(where: { PersonaBook.nameKey($0.name) == key }) { return p.personaID }
        if key == PersonaBook.nameKey(Persona.defaultMeName) || key == PersonaBook.nameKey(meName) { return Persona.meID }
        let byFirst = people.filter { PersonaBook.nameKey($0.name).split(separator: " ").first.map(String.init) == key }
        return byFirst.count == 1 ? byFirst[0].personaID : nil
    }

    /// The summary with ``SummaryItem/ownerPersonaID`` filled in where an owner matches.
    /// - Parameters:
    ///   - summary: The parsed summary.
    ///   - participants: The meeting's participants.
    ///   - meName: The user's name.
    /// - Returns: The summary; texts and owners are unchanged.
    public static func resolve(_ summary: Summary, among participants: [Participant], meName: String) -> Summary {
        var s = summary
        for si in s.sections.indices {
            for ii in s.sections[si].items.indices {
                if let owner = s.sections[si].items[ii].owner {
                    s.sections[si].items[ii].ownerPersonaID = personaID(for: owner, among: participants, meName: meName)
                }
            }
        }
        return s
    }
}

extension Summary {
    /// The summary with each resolved owner shown under the persona's current
    /// name, so a rename after summarising shows in copies and views.
    /// - Parameter book: All personas.
    /// - Returns: The summary; owners of deleted personas keep the stored name.
    public func withCurrentPersonaNames(_ book: PersonaBook) -> Summary {
        var s = self
        for si in s.sections.indices {
            for ii in s.sections[si].items.indices {
                if let id = s.sections[si].items[ii].ownerPersonaID, let p = book.persona(id) {
                    s.sections[si].items[ii].owner = p.name
                }
            }
        }
        return s
    }
}
