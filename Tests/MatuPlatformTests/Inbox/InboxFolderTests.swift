import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Reading and tidying the inbox folder on disk.
@Suite("Inbox folder on disk")
struct InboxFolderTests {
    private func touch(_ folder: URL, _ name: String, bytes: Int = 10) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    @Test func listingSeesTopLevelFilesOnly() throws {
        let folder = Fixtures.temporaryFolder("inbox")
        _ = try touch(folder, "a.m4a", bytes: 7)
        _ = try touch(folder, "notes.txt")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Imported"),
                                                withIntermediateDirectories: true)
        _ = try touch(folder.appendingPathComponent("Imported"), "old.m4a")
        let files = InboxFolder.list(folder)
        #expect(files.map(\.name) == ["a.m4a", "notes.txt"])
        #expect(files[0].size == 7)
        #expect(files[0].isDownloaded)
    }

    @Test func aHandledFileMovesIntoItsSubfolderWithoutOverwriting() throws {
        let folder = Fixtures.temporaryFolder("inbox")
        let first = try touch(folder, "a.m4a")
        let moved = try InboxFolder.move(first, to: InboxRules.importedFolder)
        #expect(moved.lastPathComponent == "a.m4a")
        let second = try touch(folder, "a.m4a")
        let again = try InboxFolder.move(second, to: InboxRules.importedFolder)
        #expect(again.lastPathComponent == "a 2.m4a")
        #expect(InboxFolder.list(folder).isEmpty)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Imported").path))
                == ["a.m4a", "a 2.m4a"])
    }

    @Test func preparingCreatesAMissingFolder() throws {
        let parent = Fixtures.temporaryFolder("inbox")
        let folder = parent.appendingPathComponent("Matu Inbox")
        try InboxFolder.prepare(folder)
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) && isDir.boolValue)
    }

    @Test("Guard: the folder is not created when its parent is missing, such as iCloud Drive turned off")
    func guardMissingParent() throws {
        let folder = Fixtures.temporaryFolder("inbox").appendingPathComponent("no-icloud/Matu Inbox")
        #expect(throws: InboxFolder.Problem.parentMissing(folder.deletingLastPathComponent().path)) {
            try InboxFolder.prepare(folder)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("Guard: listing a missing folder gives nothing rather than failing")
    func guardMissingFolder() {
        #expect(InboxFolder.list(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")).isEmpty)
    }

    @Test func determinism() throws {
        let folder = Fixtures.temporaryFolder("inbox")
        for n in ["c.m4a", "a.m4a", "b.wav"] { _ = try touch(folder, n) }
        #expect(InboxFolder.list(folder) == InboxFolder.list(folder))
        #expect(InboxFolder.list(folder).map(\.name) == ["a.m4a", "b.wav", "c.m4a"])
    }

    @Test("Functional: a settled recording in the inbox becomes a meeting's mic.caf and moves to Imported")
    func dropToImport() async throws {
        let inbox = Fixtures.temporaryFolder("inbox")
        let source = inbox.appendingPathComponent("Chat in the lab.caf")
        try FileManager.default.copyItem(at: Fixtures.me, to: source)
        let first = InboxFolder.list(inbox)
        let later = Date().addingTimeInterval(InboxRules.settle + 1)
        let ready = InboxRules.ready(InboxFolder.list(inbox), previousSizes: InboxRules.sizes(first), now: later)
        let file = try #require(ready.first)
        #expect(InboxRules.title(forFileName: file.name) == "Chat in the lab")

        let meetingFolder = Fixtures.temporaryFolder("inbox-meeting")
        let mic = try await AudioImport.prepare(inbox.appendingPathComponent(file.name), into: meetingFolder)
        _ = try InboxFolder.move(inbox.appendingPathComponent(file.name), to: InboxRules.importedFolder)
        #expect(FileManager.default.fileExists(atPath: mic.path))
        #expect(InboxFolder.list(inbox).isEmpty)
    }
}
