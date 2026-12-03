import Foundation

/// Reads and writes `personas.json` in the meetings folder.
///
/// The file sits beside the meeting folders so that it travels with them and
/// the MCP server, Finder and other tools can read it. `MeetingStore.list()`
/// ignores plain files, so it is never mistaken for a meeting.
///
/// Decoding is tolerant where a default exists and strict otherwise, like
/// `SettingsStore`: missing optional keys take defaults and unknown keys are
/// ignored, but a known key of the wrong type, a duplicate id or a blank name
/// makes the file corrupt. A failed load never changes the file.
///
/// ```swift
/// let store = PersonaStore(root: meetingsFolder)
/// var book = try store.load()          // just "Me" when there is no file
/// try book.add(name: "Priya", role: "advisor", now: Date())
/// try store.save(book)
/// ```
public struct PersonaStore: Sendable {
    /// The file name inside the meetings folder.
    public static let fileName = "personas.json"

    /// The meetings folder.
    public let root: URL

    /// - Parameter root: The meetings folder (`MeetingStore.root`).
    public init(root: URL) { self.root = root }

    /// `<root>/personas.json`.
    public var fileURL: URL { root.appendingPathComponent(Self.fileName, isDirectory: false) }

    /// Loads the personas.
    /// - Returns: The book; one holding only the user persona when there is no file.
    /// - Throws: ``PersonaError/corrupt(path:reason:)``,
    ///   ``PersonaError/unsupportedSchemaVersion(file:found:supported:)``.
    public func load() throws -> PersonaBook {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return PersonaBook() }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch {
            throw PersonaError.corrupt(path: fileURL.path, reason: error.localizedDescription)
        }
        return try Self.decode(data, path: fileURL.path)
    }

    /// Saves atomically, creating the meetings folder if needed. The same
    /// book always gives the same bytes.
    /// - Parameter book: The personas.
    /// - Throws: ``PersonaError/writeFailed(path:reason:)``.
    public func save(_ book: PersonaBook) throws {
        do {
            let data = try Self.encode(book)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw PersonaError.writeFailed(path: fileURL.path, reason: error.localizedDescription)
        }
    }

    /// The encoded file, for tests and for `save`.
    static func encode(_ book: PersonaBook) throws -> Data {
        try StoreCoding.encoder().encode(File(schemaVersion: PersonaBook.schemaVersion, personas: book.personas))
    }

    /// Decodes `personas.json`: the version first, so a newer file fails on
    /// its version rather than on a field this code does not know.
    static func decode(_ data: Data, path: String) throws -> PersonaBook {
        let decoder = StoreCoding.decoder()
        let version: Int
        do {
            guard let v = try decoder.decode(Header.self, from: data).schemaVersion else {
                throw PersonaError.corrupt(path: path, reason: "schemaVersion is missing")
            }
            version = v
        } catch let e as PersonaError { throw e } catch {
            throw PersonaError.corrupt(path: path, reason: MeetingStore.describe(error))
        }
        guard version <= PersonaBook.schemaVersion else {
            throw PersonaError.unsupportedSchemaVersion(file: fileName, found: version,
                                                        supported: PersonaBook.schemaVersion)
        }
        guard version >= 1 else { throw PersonaError.corrupt(path: path, reason: "schemaVersion \(version) is below 1") }
        let file: File
        do { file = try decoder.decode(File.self, from: data) } catch {
            throw PersonaError.corrupt(path: path, reason: MeetingStore.describe(error))
        }
        var ids = Set<String>()
        for p in file.personas {
            guard ids.insert(p.id).inserted else { throw PersonaError.corrupt(path: path, reason: "id \(p.id) appears twice") }
            guard !p.id.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw PersonaError.corrupt(path: path, reason: "a persona has a blank id")
            }
            guard !PersonaBook.oneLine(p.name).isEmpty else {
                throw PersonaError.corrupt(path: path, reason: "persona \(p.id) has a blank name")
            }
        }
        return PersonaBook(personas: file.personas)
    }

    private struct Header: Decodable { var schemaVersion: Int? }

    private struct File: Codable {
        var schemaVersion: Int
        var personas: [Persona]

        init(schemaVersion: Int, personas: [Persona]) {
            self.schemaVersion = schemaVersion
            self.personas = personas
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
            personas = try c.decodeIfPresent([Persona].self, forKey: .personas) ?? []
        }
    }
}
