import Foundation
import Testing
@testable import MatuCore

/// The inbox folder: recordings dropped in it, from a phone through iCloud
/// Drive or by hand, become in-person meetings.
@Suite("Inbox: which files are ready to import")
struct InboxRulesTests {
    static let now = Date(timeIntervalSince1970: 1_000_000)

    static func file(_ name: String, size: Int64 = 1_000, age: TimeInterval = 60,
                     downloaded: Bool = true) -> InboxFile {
        InboxFile(name: name, size: size, modified: now.addingTimeInterval(-age),
                  created: now.addingTimeInterval(-age - 30), isDownloaded: downloaded)
    }

    static func ready(_ files: [InboxFile], previous: [InboxFile]? = nil) -> [String] {
        InboxRules.ready(files, previousSizes: InboxRules.sizes(previous ?? files), now: now).map(\.name)
    }

    @Test func audioAndVideoFilesAreCandidates() {
        for name in ["New Recording 3.m4a", "talk.MP3", "a.wav", "a.caf", "a.aac", "a.aiff", "a.mp4", "a.mov"] {
            #expect(InboxRules.isCandidate(name), "\(name)")
        }
    }

    @Test func otherFilesHiddenFilesAndPlaceholdersAreNot() {
        for name in ["notes.txt", "a.pdf", "noextension", ".DS_Store", ".hidden.m4a", ".Talk.m4a.icloud", "a.m4a.download"] {
            #expect(!InboxRules.isCandidate(name), "\(name)")
        }
    }

    @Test func aSettledFileIsReady() {
        #expect(Self.ready([Self.file("a.m4a")]) == ["a.m4a"])
    }

    @Test func aFileStillGrowingWaits() {
        let before = [Self.file("a.m4a", size: 500)]
        #expect(Self.ready([Self.file("a.m4a", size: 1_000)], previous: before).isEmpty)
    }

    @Test func aFileNotSeenBeforeWaitsOneScan() {
        #expect(Self.ready([Self.file("a.m4a")], previous: []).isEmpty)
    }

    @Test func aFileChangedInTheLastTenSecondsWaits() {
        #expect(Self.ready([Self.file("a.m4a", age: 9)]).isEmpty)
        #expect(Self.ready([Self.file("a.m4a", age: 10)]) == ["a.m4a"])
    }

    @Test func aFileStillInICloudWaits() {
        #expect(Self.ready([Self.file("a.m4a", downloaded: false)]).isEmpty)
    }

    @Test func anOldStylePlaceholderNamesTheFileToDownload() {
        #expect(InboxRules.placeholderTarget(".Talk 2.m4a.icloud") == "Talk 2.m4a")
        #expect(InboxRules.placeholderTarget(".notes.txt.icloud") == nil)
        #expect(InboxRules.placeholderTarget("Talk.m4a") == nil)
    }

    @Test func readyFilesComeOldestFirst() {
        let files = [Self.file("b.m4a", age: 100), Self.file("c.m4a", age: 300), Self.file("a.m4a", age: 100)]
        #expect(Self.ready(files) == ["c.m4a", "a.m4a", "b.m4a"])
    }

    @Test func theTitleIsTheFileNameAndTheTimeTheEarlierDate() {
        #expect(InboxRules.title(forFileName: "  Lab chat with Hwisoo.m4a") == "Lab chat with Hwisoo")
        #expect(InboxRules.title(forFileName: ".m4a") == nil)
        let f = Self.file("a.m4a", age: 60)
        #expect(InboxRules.recordedAt(f) == f.created)
        let g = InboxFile(name: "a.m4a", size: 1, modified: Self.now.addingTimeInterval(-100),
                          created: Self.now, isDownloaded: true)
        #expect(InboxRules.recordedAt(g) == g.modified)
    }

    @Test func aMovedFileNeverOverwritesOne() {
        #expect(InboxRules.uniqueName("a.m4a", taken: []) == "a.m4a")
        #expect(InboxRules.uniqueName("a.m4a", taken: ["a.m4a"]) == "a 2.m4a")
        #expect(InboxRules.uniqueName("a.m4a", taken: ["a.m4a", "a 2.m4a"]) == "a 3.m4a")
        #expect(InboxRules.uniqueName("noext", taken: ["noext"]) == "noext 2")
    }

    @Test func iCloudDrivePathsReadAsFinderShowsThem() {
        #expect(InboxRules.displayPath("~/Library/Mobile Documents/com~apple~CloudDocs/Matu Inbox") == "iCloud Drive/Matu Inbox")
        #expect(InboxRules.displayPath("/Users/a/Library/Mobile Documents/com~apple~CloudDocs", home: "/Users/a") == "iCloud Drive")
        #expect(InboxRules.displayPath("~/Desktop/Phone") == "~/Desktop/Phone")
        #expect(InboxRules.displayPath("~/Library/Mobile Documents/com~apple~CloudDocsX") == "~/Library/Mobile Documents/com~apple~CloudDocsX")
    }

    @Test("Guard: an empty file is never ready")
    func guardEmpty() {
        #expect(Self.ready([Self.file("a.m4a", size: 0)]).isEmpty)
    }

    @Test("Guard: a file dated in the future waits instead of importing at once")
    func guardFuture() {
        #expect(Self.ready([Self.file("a.m4a", age: -3_600)]).isEmpty)
    }

    @Test func determinism() {
        let files = [Self.file("b.m4a", age: 100), Self.file("a.m4a", age: 100), Self.file("x.txt")]
        #expect(Self.ready(files) == Self.ready(files.reversed()))
    }
}
