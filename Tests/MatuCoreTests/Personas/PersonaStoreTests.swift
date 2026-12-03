import Foundation
import Testing
@testable import MatuCore

enum PersonaFixtures {
    static let t0 = Date(timeIntervalSince1970: 1_796_000_000)

    /// Me, Priya (advisor) and Sam, with fixed ids.
    static func book() throws -> PersonaBook {
        var b = PersonaBook()
        try b.add(name: "Priya Raman", role: "advisor", now: t0, id: "p-00000001")
        try b.add(name: "Sam Lee", now: t0, id: "p-00000002")
        return b
    }
}

@Suite("PersonaBook")
struct PersonaBookTests {
    @Test func alwaysHoldsMeFirst() throws {
        #expect(PersonaBook().personas.map(\.id) == ["me"])
        let b = try PersonaFixtures.book()
        #expect(b.personas.map(\.id) == ["me", "p-00000001", "p-00000002"])
        #expect(b.me.name == "Me")
    }

    @Test func addTrimsAndDropsBlankFields() throws {
        var b = PersonaBook()
        let p = try b.add(name: "  Priya \n Raman ", role: "  ", notes: "", now: PersonaFixtures.t0, id: "p-1")
        #expect(p.name == "Priya Raman")
        #expect(p.role == nil && p.notes == nil)
        #expect(b.persona(named: "PRIYA raman")?.id == "p-1")
    }

    @Test func guardEmptyName() {
        var b = PersonaBook()
        #expect(throws: PersonaError.emptyName) { try b.add(name: "  ", now: PersonaFixtures.t0) }
    }

    @Test func guardDuplicateNameIgnoringCaseAndAccents() throws {
        var b = PersonaBook()
        try b.add(name: "José", now: PersonaFixtures.t0, id: "p-1")
        #expect(throws: PersonaError.duplicateName("José")) { try b.add(name: "jose", now: PersonaFixtures.t0) }
        #expect(throws: PersonaError.duplicateName("Me")) { try b.add(name: "me", now: PersonaFixtures.t0) }
    }

    @Test func renameMeAndUpdateBumpsDateOnlyOnChange() throws {
        var b = try PersonaFixtures.book()
        let later = PersonaFixtures.t0.addingTimeInterval(60)
        let me = try b.update("me", name: "Kaus", role: nil, notes: nil, now: later)
        #expect(me.name == "Kaus" && me.updatedAt == later)
        let same = try b.update("p-00000001", name: "Priya Raman", role: "advisor", notes: nil, now: later)
        #expect(same.updatedAt == PersonaFixtures.t0)
        #expect(throws: PersonaError.unknownPersona(id: "p-x")) {
            try b.update("p-x", name: "X", role: nil, notes: nil, now: later)
        }
    }

    @Test func guardRemoveMe() throws {
        var b = try PersonaFixtures.book()
        #expect(throws: PersonaError.cannotRemoveMe) { try b.remove("me") }
        try b.remove("p-00000002")
        #expect(b.persona("p-00000002") == nil)
    }
}

@Suite("PersonaStore")
struct PersonaStoreTests {
    @Test func missingFileGivesJustMe() throws {
        let root = try TempRoot()
        let book = try PersonaStore(root: root.url).load()
        #expect(book == PersonaBook())
        #expect(!FileManager.default.fileExists(atPath: root.url.appendingPathComponent("personas.json").path))
    }

    @Test func roundTrips() throws {
        let root = try TempRoot()
        let store = PersonaStore(root: root.url)
        var book = try PersonaFixtures.book()
        try book.update("p-00000002", name: "Sam Lee", role: "co-author", notes: "Runs the GPU box",
                        now: PersonaFixtures.t0.addingTimeInterval(5))
        try store.save(book)
        #expect(try store.load() == book)
    }

    @Test func determinismSameBookSameBytes() throws {
        let a = try TempRoot(), b = try TempRoot()
        try PersonaStore(root: a.url).save(try PersonaFixtures.book())
        try PersonaStore(root: b.url).save(try PersonaFixtures.book())
        let da = try Data(contentsOf: a.url.appendingPathComponent("personas.json"))
        let db = try Data(contentsOf: b.url.appendingPathComponent("personas.json"))
        #expect(!da.isEmpty && da == db)
        let text = String(decoding: da, as: UTF8.self)
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(!text.contains("voiceSamples"))   // omitted while empty
    }

    @Test func savedFileIsReadableJSONWithMeFirst() throws {
        let root = try TempRoot()
        try PersonaStore(root: root.url).save(try PersonaFixtures.book())
        let data = try Data(contentsOf: root.url.appendingPathComponent("personas.json"))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let list = try #require(obj["personas"] as? [[String: Any]])
        #expect(list.map { $0["id"] as? String } == ["me", "p-00000001", "p-00000002"])
        #expect(list[1]["role"] as? String == "advisor")
    }

    @Test func tolerantMissingKeysAndUnknownKeys() throws {
        let root = try TempRoot()
        let json = #"{"schemaVersion":1,"future":true,"personas":[{"id":"p-1","name":"Ana","extra":3}]}"#
        try Data(json.utf8).write(to: root.url.appendingPathComponent("personas.json"))
        let book = try PersonaStore(root: root.url).load()
        #expect(book.personas.map(\.id) == ["me", "p-1"])   // Me is added back
        #expect(book.persona("p-1")?.createdAt == Date(timeIntervalSince1970: 0))
        let noList = #"{"schemaVersion":1}"#
        try Data(noList.utf8).write(to: root.url.appendingPathComponent("personas.json"))
        #expect(try PersonaStore(root: root.url).load() == PersonaBook())
    }

    @Test(arguments: [
        "not json",
        #"{"schemaVersion":1,"personas":[{"id":"p-1"}]}"#,                       // no name
        #"{"schemaVersion":1,"personas":[{"id":"p-1","name":7}]}"#,              // wrong type
        #"{"schemaVersion":1,"personas":[{"id":"p-1","name":"  "}]}"#,           // blank name
        #"{"schemaVersion":1,"personas":[{"id":"p-1","name":"A"},{"id":"p-1","name":"B"}]}"#, // duplicate id
        #"{"schemaVersion":0,"personas":[]}"#,                                   // version below 1
        #"{"personas":[]}"#,                                                     // no version
    ])
    func guardCorruptFileIsReportedAndLeftAlone(_ json: String) throws {
        let root = try TempRoot()
        let url = root.url.appendingPathComponent("personas.json")
        try Data(json.utf8).write(to: url)
        #expect {
            try PersonaStore(root: root.url).load()
        } throws: { error in
            if case PersonaError.corrupt(let path, _) = error { return path == url.path }
            return false
        }
        #expect(try Data(contentsOf: url) == Data(json.utf8))
    }

    @Test func guardNewerSchemaVersion() throws {
        let root = try TempRoot()
        let json = #"{"schemaVersion":2,"personas":[{"id":"p-1","name":{"first":"A"}}]}"#
        try Data(json.utf8).write(to: root.url.appendingPathComponent("personas.json"))
        #expect(throws: PersonaError.unsupportedSchemaVersion(file: "personas.json", found: 2, supported: 1)) {
            try PersonaStore(root: root.url).load()
        }
    }

    @Test func guardWriteFailureKeepsOldFile() throws {
        let root = try TempRoot()
        let store = PersonaStore(root: root.url)
        try store.save(try PersonaFixtures.book())
        let before = try Data(contentsOf: store.fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.url.path) }
        #expect {
            try store.save(PersonaBook())
        } throws: { error in
            if case PersonaError.writeFailed = error { return true }
            return false
        }
        #expect(try Data(contentsOf: store.fileURL) == before)
    }

    @Test func meetingListIgnoresPersonasFile() throws {
        let root = try TempRoot()
        try PersonaStore(root: root.url).save(try PersonaFixtures.book())
        let store = MeetingStore(root: root.url)
        try store.create(StoreFixtures.meeting())
        let listing = try store.list()
        #expect(listing.meetings.map(\.id) == ["2026-11-30_140000_abcd"])
        #expect(listing.problems.isEmpty)
    }
}
