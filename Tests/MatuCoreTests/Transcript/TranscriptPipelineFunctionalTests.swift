import Foundation
import Testing
@testable import MatuCore

/// Functional test for the transcript blocks together: fixture tracks →
/// merge (with echo removal) → align notes → render `transcript.md`.
@Suite("Transcript pipeline (functional)")
struct TranscriptPipelineFunctionalTests {
    private struct Fixture: Decodable {
        var title: String
        var date: Date
        var speakerNames: [String: String]
        var mic: [TranscriptSegment]
        var system: [TranscriptSegment]
        var notes: [NoteLine]
    }

    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/transcript")

    private func load() throws -> Fixture {
        let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("call-2min.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Fixture.self, from: data)
    }

    private func run(_ f: Fixture) throws -> (merged: [TranscriptSegment], notes: [AlignedNote], markdown: String) {
        let merged = try TranscriptMerger.validated(mic: f.mic, system: f.system)
        let notes = try NotesAligner.validated(f.notes, to: merged)
        var names: [Speaker: String] = [:]
        for (k, v) in f.speakerNames {
            names[try #require(Speaker(rawValue: k))] = v
        }
        let md = TranscriptRenderer.markdown(title: f.title, date: f.date, segments: merged,
                                             speakerNames: names, timeZone: TimeZone(identifier: "UTC")!)
        return (merged, notes, md)
    }

    @Test("2-minute call: echo dropped, overlap kept, notes aligned, transcript.md matches byte for byte")
    func endToEnd() throws {
        let f = try load()
        let out = try run(f)

        // Echo of the advisor's line is gone; the genuine overlap is kept.
        #expect(!out.merged.contains { $0.text.contains("getting block") })
        #expect(out.merged.contains { $0.speaker == .me && $0.text == "Wait, which Friday?" })
        #expect(out.merged.count == f.mic.count + f.system.count - 2)  // one echo, one blank

        let expectedMD = try Data(contentsOf: Self.fixtures.appendingPathComponent("call-2min.expected.md"))
        #expect(Data(out.markdown.utf8) == expectedMD, "got:\n\(out.markdown)")

        let expectedNotes = try JSONDecoder().decode(
            [AlignedNote].self,
            from: Data(contentsOf: Self.fixtures.appendingPathComponent("call-2min.expected-notes.json")))
        #expect(out.notes == expectedNotes)
    }

    @Test("Running the pipeline twice gives byte-identical output")
    func deterministic() throws {
        let f = try load()
        let a = try run(f)
        let b = try run(f)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(Data(a.markdown.utf8) == Data(b.markdown.utf8))
        #expect(try encoder.encode(a.merged) == encoder.encode(b.merged))
        #expect(try encoder.encode(a.notes) == encoder.encode(b.notes))
    }
}
