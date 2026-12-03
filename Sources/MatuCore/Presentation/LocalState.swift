import Foundation

/// App-owned state that the meeting folder format has no place for yet:
/// ticked action items, speaker renames and custom summary templates.
///
/// Kept in `~/Library/Application Support/Matu/app-state.json`, keyed by
/// meeting ID.
public struct LocalState: Codable, Hashable, Sendable {
    /// The schema version this Matu writes; a file with a higher one is not read.
    public static let schemaVersion = 1

    /// The schema version the state was written with.
    public var schemaVersion: Int
    /// Meeting ID → keys of ticked action items (`ActionItem.key`).
    public var doneActions: [String: Set<String>]
    /// Meeting ID → speaker raw value → name.
    public var speakerNames: [String: [String: String]]
    /// The user's own templates, and edited copies of built-in ones (same ID).
    public var customTemplates: [SummaryTemplate]

    /// Creates a state at the current schema version; every other parameter
    /// sets the property of the same name.
    public init(doneActions: [String: Set<String>] = [:], speakerNames: [String: [String: String]] = [:],
                customTemplates: [SummaryTemplate] = []) {
        self.schemaVersion = Self.schemaVersion
        self.doneActions = doneActions
        self.speakerNames = speakerNames
        self.customTemplates = customTemplates
    }

    /// The renames for one meeting, by speaker.
    public func renames(for meetingID: String) -> [Speaker: String] {
        var out: [Speaker: String] = [:]
        for (k, v) in speakerNames[meetingID] ?? [:] {
            if let s = Speaker(rawValue: k) { out[s] = v }
        }
        return out
    }
}

/// Errors reading or writing `app-state.json`.
public enum LocalStateError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file exists but is not valid; it is left untouched.
    case corrupt(path: String, reason: String)
    /// The file is from a newer Matu.
    case unsupportedSchemaVersion(Int)
    case writeFailed(path: String, reason: String)

    /// A plain sentence for the user.
    public var description: String {
        switch self {
        case .corrupt(let p, let r): return "\(p) could not be read (\(r)). It is left as it is; ticks, speaker names and custom templates are not saved until it is fixed or moved away."
        case .unsupportedSchemaVersion(let v): return "app-state.json has schema version \(v), newer than this Matu understands (\(LocalState.schemaVersion))."
        case .writeFailed(let p, let r): return "\(p) could not be written: \(r)"
        }
    }
}

/// Reads and writes `LocalState`.
public struct LocalStateStore: Sendable {
    /// The state file.
    public let fileURL: URL

    /// `~/Library/Application Support/Matu/app-state.json`.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Matu/app-state.json")
    }

    /// - Parameter fileURL: The state file; a temporary file in tests.
    public init(fileURL: URL = LocalStateStore.defaultURL) {
        self.fileURL = fileURL
    }

    /// Loads the state.
    /// - Returns: The saved state, or an empty one when no file exists yet.
    /// - Throws: `LocalStateError.corrupt` for an unreadable or invalid
    ///   file and `.unsupportedSchemaVersion` for a newer one. The caller
    ///   must then not save, so the file is never overwritten.
    public func load() throws -> LocalState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return LocalState() }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch {
            throw LocalStateError.corrupt(path: fileURL.path, reason: error.localizedDescription)
        }
        struct Version: Decodable { var schemaVersion: Int }
        let version: Int
        do { version = try JSONDecoder().decode(Version.self, from: data).schemaVersion } catch {
            throw LocalStateError.corrupt(path: fileURL.path, reason: "not a Matu state file")
        }
        guard version <= LocalState.schemaVersion else { throw LocalStateError.unsupportedSchemaVersion(version) }
        do { return try JSONDecoder().decode(LocalState.self, from: data) } catch {
            throw LocalStateError.corrupt(path: fileURL.path, reason: "\(error)")
        }
    }

    /// Saves atomically, creating the folder if needed.
    /// - Throws: `LocalStateError.writeFailed`.
    public func save(_ state: LocalState) throws {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(state).write(to: fileURL, options: .atomic)
        } catch {
            throw LocalStateError.writeFailed(path: fileURL.path, reason: error.localizedDescription)
        }
    }
}

// MARK: - Templates

/// Problems with a template being edited.
public enum TemplateEditError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyName
    case noSections
    case emptySection(index: Int)
    case duplicateSection(String)

    /// A plain sentence for the template editor.
    public var description: String {
        switch self {
        case .emptyName: return "Give the template a name."
        case .noSections: return "Add at least one section."
        case .emptySection(let i): return "Section \(i + 1) has no title."
        case .duplicateSection(let t): return "“\(t)” appears twice. Each section needs its own title."
        }
    }
}

/// Built-in templates plus the user's own, as the Settings list and the
/// pickers show them.
public struct TemplateCatalog: Hashable, Sendable {
    /// The built-in templates, in order.
    public let builtIn: [SummaryTemplate]
    /// The user's templates and edited copies of built-ins.
    public let custom: [SummaryTemplate]

    /// Creates a catalogue; every parameter sets the property of the same name.
    public init(builtIn: [SummaryTemplate] = BuiltInTemplates.all, custom: [SummaryTemplate]) {
        self.builtIn = builtIn
        self.custom = custom
    }

    /// Built-ins in order, each replaced by an edited copy if one exists,
    /// then the user's new templates in order.
    public var all: [SummaryTemplate] {
        let byID = Dictionary(custom.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let builtInIDs = Set(builtIn.map(\.id))
        return builtIn.map { byID[$0.id] ?? $0 } + custom.filter { !builtInIDs.contains($0.id) }
    }

    /// Whether `id` is a built-in template that the user has edited.
    public func isEdited(_ id: String) -> Bool {
        builtIn.contains { $0.id == id } && custom.contains { $0.id == id }
    }

    /// The template with `id`.
    public func template(_ id: String) -> SummaryTemplate? {
        all.first { $0.id == id }
    }

    /// Checks a template before it is saved.
    /// - Parameter t: The edited template.
    /// - Returns: The template with name and section titles trimmed.
    /// - Throws: `TemplateEditError` for an empty name, no sections, a blank
    ///   section, or two sections with the same title (ignoring case).
    public static func validated(_ t: SummaryTemplate) throws -> SummaryTemplate {
        var out = t
        out.name = t.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.name.isEmpty else { throw TemplateEditError.emptyName }
        out.sections = t.sections.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !out.sections.isEmpty else { throw TemplateEditError.noSections }
        var seen = Set<String>()
        for (i, s) in out.sections.enumerated() {
            guard !s.isEmpty else { throw TemplateEditError.emptySection(index: i) }
            guard seen.insert(s.lowercased()).inserted else { throw TemplateEditError.duplicateSection(s) }
        }
        return out
    }

    /// A new, unused ID made from a name: lower-case letters, digits and
    /// hyphens, with `-2`, `-3`… added when taken.
    public func newID(for name: String) -> String {
        let slug = name.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? String($0) : "-" }
            .joined().split(separator: "-").joined(separator: "-")
        let base = slug.isEmpty ? "template" : slug
        let taken = Set(all.map(\.id))
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }
}
