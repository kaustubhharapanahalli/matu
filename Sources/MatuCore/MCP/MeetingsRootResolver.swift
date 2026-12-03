import Foundation

/// Where the MCP server's meetings folder came from.
public enum MeetingsRootSource: String, Hashable, Sendable {
    /// The `--root <path>` argument.
    case argument
    /// The `MATU_ROOT` environment variable.
    case environment
    /// `AppSettings.meetingsFolder` from `settings.json`.
    case settings
    /// Settings could not be loaded, so the default `~/Meetings` is used (and logged).
    case defaultAfterSettingsFailure
}

/// The resolved meetings folder, where it came from, and lines to log.
public struct MeetingsRootResolution: Hashable, Sendable {
    /// The meetings folder, absolute, with `~` expanded.
    public var url: URL
    /// Which input gave it.
    public var source: MeetingsRootSource
    /// Diagnostic lines for stderr. Always says where the folder came from.
    public var log: [String]
}

/// A command line the server refuses to start with.
public enum MeetingsRootError: Error, Hashable, Sendable, CustomStringConvertible {
    /// `--root` with no value or an empty one.
    case missingValue
    /// `--root` given twice.
    case duplicateRoot
    /// An argument the server does not know.
    case unknownArgument(String)

    /// A plain sentence for the command line.
    public var description: String {
        switch self {
        case .missingValue: return "--root needs a folder path"
        case .duplicateRoot: return "--root was given more than once"
        case .unknownArgument(let a): return "unknown argument \"\(a)\""
        }
    }
}

/// Decides which meetings folder the MCP server reads.
///
/// The order is: `--root <path>`, then `MATU_ROOT`, then the folder in the
/// app's settings, then the default `~/Meetings` when settings cannot be
/// loaded. That last step is a deliberate default and is always logged.
/// Every input is injected, so the order is testable without touching the
/// real environment or settings file.
public enum MeetingsRootResolver {
    /// Resolves the meetings folder.
    /// - Parameters:
    ///   - arguments: Command-line arguments without the program name.
    ///   - environment: The process environment.
    ///   - currentDirectory: Base for relative paths.
    ///   - loadSettings: Loads the app settings; called only when neither
    ///     `--root` nor a non-empty `MATU_ROOT` is given.
    /// - Returns: The folder, its source and log lines.
    /// - Throws: `MeetingsRootError` for a bad command line.
    public static func resolve(arguments: [String], environment: [String: String], currentDirectory: URL,
                               loadSettings: () throws -> AppSettings) throws -> MeetingsRootResolution {
        var root: String?
        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            guard arg == "--root" else { throw MeetingsRootError.unknownArgument(arg) }
            guard root == nil else { throw MeetingsRootError.duplicateRoot }
            guard i + 1 < arguments.count, !arguments[i + 1].isEmpty else { throw MeetingsRootError.missingValue }
            root = arguments[i + 1]
            i += 2
        }

        if let root {
            let url = absolute(root, currentDirectory)
            return MeetingsRootResolution(url: url, source: .argument,
                                          log: ["meetings folder \(url.path) (from --root)"])
        }
        var log: [String] = []
        if let env = environment["MATU_ROOT"] {
            if env.isEmpty {
                log.append("MATU_ROOT is set but empty; ignoring it")
            } else {
                let url = absolute(env, currentDirectory)
                return MeetingsRootResolution(url: url, source: .environment,
                                              log: ["meetings folder \(url.path) (from MATU_ROOT)"])
            }
        }
        do {
            let url = try loadSettings().meetingsFolderURL
            log.append("meetings folder \(url.path) (from the app settings)")
            return MeetingsRootResolution(url: url, source: .settings, log: log)
        } catch {
            let url = AppSettings().meetingsFolderURL
            log.append("could not load settings (\(error)); using the default meetings folder \(url.path)")
            return MeetingsRootResolution(url: url, source: .defaultAfterSettingsFailure, log: log)
        }
    }

    private static func absolute(_ path: String, _ base: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL }
        return base.appendingPathComponent(expanded, isDirectory: true).standardizedFileURL
    }
}
