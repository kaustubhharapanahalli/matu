import Foundation

/// One transcript line tagged with a persona.
public struct LineAssignment: Codable, Hashable, Sendable {
    /// The line's index in `transcript.json`.
    public var index: Int
    /// The line's start time when it was tagged. A line whose start no longer
    /// matches was tagged on an earlier transcript and is stale.
    public var start: Double
    /// The persona the line is tagged with.
    public var personaID: String

    /// Creates a line tag.
    public init(index: Int, start: Double, personaID: String) {
        self.index = index
        self.start = start
        self.personaID = personaID
    }
}

/// Who spoke in one meeting: the content of the meeting's `speakers.json`.
///
/// A whole track (`me`, `others`, `room`) can be given a persona, and single
/// lines can override it. `transcript.json` is never changed; a meeting
/// without this file reads exactly as before.
public struct SpeakerAssignments: Hashable, Sendable {
    /// The `speakers.json` format this code writes and the newest it reads.
    public static let schemaVersion = 1

    /// Persona per track.
    public private(set) var tracks: [Speaker: String]
    /// Per-line overrides, sorted by index, at most one per line.
    public private(set) var lines: [LineAssignment]

    /// Creates tags from `tracks` and `lines` as given. `lines` should already
    /// be sorted by index, with at most one per line.
    public init(tracks: [Speaker: String] = [:], lines: [LineAssignment] = []) {
        self.tracks = tracks
        self.lines = lines
    }

    /// `true` when nothing is tagged.
    public var isEmpty: Bool { tracks.isEmpty && lines.isEmpty }

    /// Gives a whole track a persona.
    /// - Parameters:
    ///   - speaker: The track.
    ///   - personaID: The persona; `nil` removes the track's tag.
    public mutating func assignTrack(_ speaker: Speaker, to personaID: String?) {
        tracks[speaker] = personaID
    }

    /// Tags single lines, overriding their track's persona.
    /// - Parameters:
    ///   - indices: Line indices in `transcript`, in any order.
    ///   - personaID: The persona; `nil` removes the lines' tags.
    ///   - transcript: The meeting's transcript; the lines' start times are recorded.
    /// - Throws: ``PersonaError/lineOutOfRange(index:count:)`` when any index is
    ///   outside the transcript. Nothing is changed then.
    public mutating func assign(lines indices: [Int], to personaID: String?,
                                in transcript: [TranscriptSegment]) throws {
        for i in indices where !transcript.indices.contains(i) {
            throw PersonaError.lineOutOfRange(index: i, count: transcript.count)
        }
        let set = Set(indices)
        var next = lines.filter { !set.contains($0.index) }
        if let personaID {
            next += set.map { LineAssignment(index: $0, start: transcript[$0].start, personaID: personaID) }
        }
        lines = next.sorted { $0.index < $1.index }
    }

    /// The persona tagged on one line, ignoring its track.
    /// - Parameter index: The line index.
    /// - Returns: The persona id, or `nil`.
    public func personaID(forLine index: Int) -> String? {
        lines.first { $0.index == index }?.personaID
    }

    /// Every persona this meeting refers to.
    public var personaIDs: Set<String> { Set(tracks.values).union(lines.map(\.personaID)) }

    /// Points every tag of one persona at another, or removes them.
    /// - Parameters:
    ///   - id: The persona being merged or deleted.
    ///   - replacement: The persona to use instead; `nil` removes the tags.
    public mutating func replacePersona(_ id: String, with replacement: String?) {
        for (track, p) in tracks where p == id { tracks[track] = replacement }
        lines = lines.compactMap { l in
            guard l.personaID == id else { return l }
            guard let replacement else { return nil }
            return LineAssignment(index: l.index, start: l.start, personaID: replacement)
        }
    }

    /// The assignments without line tags that no longer match `transcript`
    /// (index past the end, or a different start time).
    /// - Parameter transcript: The current transcript.
    /// - Returns: The cleaned assignments; track tags are kept.
    public func droppingStaleLines(for transcript: [TranscriptSegment]) -> SpeakerAssignments {
        SpeakerAssignments(tracks: tracks, lines: lines.filter { Self.matches($0, transcript) })
    }

    static func matches(_ l: LineAssignment, _ transcript: [TranscriptSegment]) -> Bool {
        transcript.indices.contains(l.index) && abs(transcript[l.index].start - l.start) < 0.0005
    }
}

extension SpeakerAssignments {
    private struct File: Codable {
        var schemaVersion: Int
        var tracks: [String: String]
        var lines: [LineAssignment]

        init(schemaVersion: Int, tracks: [String: String], lines: [LineAssignment]) {
            self.schemaVersion = schemaVersion
            self.tracks = tracks
            self.lines = lines
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
            tracks = try c.decodeIfPresent([String: String].self, forKey: .tracks) ?? [:]
            lines = try c.decodeIfPresent([LineAssignment].self, forKey: .lines) ?? []
        }
    }

    private struct Header: Decodable { var schemaVersion: Int? }

    /// Errors from ``decode(_:)`` that are not a newer version.
    struct Invalid: Error, CustomStringConvertible { var description: String }

    /// The bytes of `speakers.json`. The same assignments give the same bytes.
    static func encode(_ a: SpeakerAssignments) throws -> Data {
        let tracks = Dictionary(uniqueKeysWithValues: a.tracks.map { ($0.key.rawValue, $0.value) })
        return try StoreCoding.encoder().encode(File(schemaVersion: schemaVersion, tracks: tracks, lines: a.lines))
    }

    /// Reads `speakers.json`: version first, then tolerant of missing keys,
    /// strict about wrong types, unknown tracks and duplicate lines.
    /// - Throws: ``PersonaError/unsupportedSchemaVersion(file:found:supported:)``
    ///   or ``Invalid``.
    static func decode(_ data: Data) throws -> SpeakerAssignments {
        let decoder = StoreCoding.decoder()
        let version = (try decoder.decode(Header.self, from: data).schemaVersion) ?? 1
        guard version <= schemaVersion else {
            throw PersonaError.unsupportedSchemaVersion(file: MeetingFile.speakersJSON.fileName,
                                                        found: version, supported: schemaVersion)
        }
        guard version >= 1 else { throw Invalid(description: "schemaVersion \(version) is below 1") }
        let file = try decoder.decode(File.self, from: data)
        var tracks: [Speaker: String] = [:]
        for (key, id) in file.tracks {
            guard let speaker = Speaker(rawValue: key) else { throw Invalid(description: "unknown track \(key)") }
            tracks[speaker] = id
        }
        let indices = file.lines.map(\.index)
        guard Set(indices).count == indices.count else { throw Invalid(description: "a line is tagged twice") }
        return SpeakerAssignments(tracks: tracks, lines: file.lines.sorted { $0.index < $1.index })
    }
}

extension MeetingStore {
    /// Writes the meeting's `speakers.json` atomically.
    /// - Parameters:
    ///   - assignments: The speaker tags.
    ///   - id: The meeting id.
    /// - Throws: `StoreError.notFound`, `StoreError.invalidID`, `StoreError.writeFailed`.
    public func saveSpeakerAssignments(_ assignments: SpeakerAssignments, id: String) throws {
        let folder = try existingFolder(id)
        let data: Data
        do { data = try SpeakerAssignments.encode(assignments) } catch {
            throw StoreError.writeFailed(id: id, file: .speakersJSON, reason: Self.describe(error))
        }
        do {
            try data.write(to: folder.appendingPathComponent(MeetingFile.speakersJSON.fileName), options: .atomic)
        } catch {
            throw StoreError.writeFailed(id: id, file: .speakersJSON, reason: error.localizedDescription)
        }
    }

    /// Reads the meeting's `speakers.json`.
    /// - Parameter id: The meeting id.
    /// - Returns: The tags, or `nil` when the meeting was never tagged.
    /// - Throws: `StoreError.notFound`, `StoreError.corrupt`,
    ///   ``PersonaError/unsupportedSchemaVersion(file:found:supported:)``.
    public func loadSpeakerAssignments(id: String) throws -> SpeakerAssignments? {
        let url = try existingFolder(id).appendingPathComponent(MeetingFile.speakersJSON.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try SpeakerAssignments.decode(try Data(contentsOf: url))
        } catch let e as PersonaError {
            throw e
        } catch {
            throw StoreError.corrupt(id: id, file: .speakersJSON, reason: Self.describe(error))
        }
    }
}
