import Foundation

/// The speech fixtures and the sentences spoken in them.
///
/// The two clips are made with macOS `say` the first time a test asks for one,
/// into a temporary folder, and are never committed. Apple's licence lets the
/// system voices be used for personal, non-commercial work but not published
/// or redistributed, so a public repository must not carry their output.
///
/// Format: 16 kHz mono little-endian 32-bit float CAF, about 10 s per clip.
/// Failing to make a clip stops the test run with the reason: a missing
/// fixture must never look like a passing test.
enum Fixtures {
    /// Voices that ship with macOS. Different voices for the two tracks, so the
    /// clips sound like two people.
    static let meVoice = "Samantha"
    static let othersVoice = "Daniel"

    static let meText = "Thanks everyone for joining today. We will review the budget for the spring launch, and then agree on the next steps for the website. Please send me your notes by Friday."
    static let othersText = "The design team finished the new homepage last week. We need two more weeks to test the checkout page before the release. I will share the test plan this afternoon."

    /// Made once per test process; Swift initialises a static `let` exactly
    /// once, even when tests run in parallel.
    static let me = speak(meText, voice: meVoice, to: "me.caf")
    static let others = speak(othersText, voice: othersVoice, to: "others.caf")

    private static let folder = temporaryFolder("speech-fixtures")

    /// Longest wait for one clip. `say` takes about a second here.
    static let sayTimeout: TimeInterval = 120

    private static func speak(_ text: String, voice: String, to name: String) -> URL {
        let url = folder.appendingPathComponent(name)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", voice, "--data-format=LEF32@16000", "-o", url.path, text]
        do { try p.run() } catch { fatalError("could not run say for \(name): \(error)") }
        // A say that never exits must stop the run with a reason, not freeze
        // it: every test needing a clip waits here, and on a 3-core CI runner
        // that is the whole thread pool.
        let deadline = Date().addingTimeInterval(sayTimeout)
        while p.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if p.isRunning {
            p.terminate()
            fatalError("say did not finish \(name) within \(Int(sayTimeout)) s; is speech synthesis available here?")
        }
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else {
            fatalError("say exited \(p.terminationStatus) making \(name); is the \(voice) voice installed?")
        }
        return url
    }

    /// Lower-cased words of `text`, punctuation removed.
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }
    }

    static func temporaryFolder(_ tag: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("matu-\(tag)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
