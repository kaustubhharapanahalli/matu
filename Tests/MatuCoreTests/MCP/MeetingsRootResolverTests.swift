import Foundation
import Testing
@testable import MatuCore

/// Resolution order: `--root`, then `MATU_ROOT`, then settings, then the
/// logged default.
@Suite("MCP meetings root resolution")
struct MeetingsRootResolverTests {
    struct SettingsBroken: Error, CustomStringConvertible {
        var description: String { "settings.json is corrupt" }
    }

    private static let cwd = URL(fileURLWithPath: "/work", isDirectory: true)

    private static func settings(_ folder: String) -> () throws -> AppSettings {
        { var s = AppSettings(); s.meetingsFolder = folder; return s }
    }

    private static func resolve(_ args: [String], env: [String: String] = [:],
                                settings: @escaping () throws -> AppSettings = settings("/from/settings"))
        throws -> MeetingsRootResolution {
        try MeetingsRootResolver.resolve(arguments: args, environment: env, currentDirectory: cwd,
                                         loadSettings: settings)
    }

    @Test("--root wins over the environment and settings")
    func argumentFirst() throws {
        var settingsRead = false
        let r = try Self.resolve(["--root", "/arg/Meetings"], env: ["MATU_ROOT": "/env/Meetings"],
                                 settings: { settingsRead = true; return AppSettings() })
        #expect(r.url.path == "/arg/Meetings")
        #expect(r.source == .argument)
        #expect(!settingsRead, "settings are not read when --root is given")
    }

    @Test("MATU_ROOT wins over settings")
    func environmentSecond() throws {
        let r = try Self.resolve([], env: ["MATU_ROOT": "/env/Meetings"])
        #expect(r.url.path == "/env/Meetings")
        #expect(r.source == .environment)
    }

    @Test("Settings give the folder when neither --root nor MATU_ROOT is set")
    func settingsThird() throws {
        let r = try Self.resolve([])
        #expect(r.url.path == "/from/settings")
        #expect(r.source == .settings)
    }

    @Test("Unloadable settings fall back to the default folder, and say so in the log")
    func settingsFailureIsLogged() throws {
        let r = try Self.resolve([], settings: { throw SettingsBroken() })
        #expect(r.url == AppSettings().meetingsFolderURL)
        #expect(r.source == .defaultAfterSettingsFailure)
        #expect(r.log.contains { $0.contains("settings.json is corrupt") && $0.contains(AppSettings().meetingsFolderURL.path) })
    }

    @Test("The real SettingsError for a corrupt file takes the logged fallback too")
    func settingsStoreError() throws {
        let r = try Self.resolve([], settings: { throw SettingsError.corrupt(path: "/s.json", reason: "bad") })
        #expect(r.source == .defaultAfterSettingsFailure)
        #expect(!r.log.isEmpty)
    }

    @Test("Every resolution logs where the folder came from")
    func alwaysLogged() throws {
        #expect(try Self.resolve(["--root", "/a"]).log.contains { $0.contains("--root") && $0.contains("/a") })
        #expect(try Self.resolve([], env: ["MATU_ROOT": "/e"]).log.contains { $0.contains("MATU_ROOT") })
        #expect(try Self.resolve([]).log.contains { $0.contains("settings") })
    }

    @Test("~ is expanded and relative paths resolve against the working directory")
    func pathForms() throws {
        let home = (("~" as NSString).expandingTildeInPath as String)
        #expect(try Self.resolve(["--root", "~/M"]).url.path == home + "/M")
        #expect(try Self.resolve(["--root", "rel/M"]).url.path == "/work/rel/M")
        #expect(try Self.resolve([], env: ["MATU_ROOT": "~/E"]).url.path == home + "/E")
    }

    @Test("An empty MATU_ROOT is ignored, with a log line")
    func emptyEnvironment() throws {
        let r = try Self.resolve([], env: ["MATU_ROOT": ""])
        #expect(r.source == .settings)
        #expect(r.log.contains { $0.contains("MATU_ROOT is set but empty") })
    }

    @Test("Bad arguments are errors, never ignored", arguments: [
        ["--root"], ["--root", ""], ["--root", "/a", "--root", "/b"], ["--verbose"], ["/a"],
    ])
    func badArguments(args: [String]) {
        #expect(throws: MeetingsRootError.self) { try Self.resolve(args) }
    }
}
