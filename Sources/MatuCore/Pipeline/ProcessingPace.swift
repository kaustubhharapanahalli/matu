import Foundation

/// How hard Matu's own work runs: transcribing and finding voices.
///
/// Why it exists (decided 2026-12-09): at full speed, transcribing a
/// 23-minute call made other apps wait up to 294 ms to start a program. On
/// the efficiency cores that fell to 29 ms, but the transcription took about
/// nine times longer. The user does not mind the wait while they work, and
/// wants full speed once they step away.
///
/// What it cannot do, measured the same day: the summary is written by the
/// model server, a separate process this pace does not reach. Putting that
/// server at background priority made a summary slower (122 s against 82 s)
/// and its worst stall longer (1.7 s against 0.15 s), so it is left alone;
/// ``SummarySchedule`` decides when summaries run instead. Moving to full
/// speed mid-run helps only partly: after the switch at 64 s, transcription
/// needed 101 s more, against about 32 s for a whole full-speed run. A run
/// that has sped up does not slow down again when the user returns.
public struct ProcessingPace: Codable, Hashable, Sendable {
    /// The pace the user chose.
    public enum Mode: String, Codable, CaseIterable, Hashable, Sendable {
        /// Always on the efficiency cores.
        case gentle
        /// On the efficiency cores, moving to full speed once the Mac has had
        /// no keyboard or mouse input for `idleMinutes`.
        case gentleUntilIdle
        /// At full speed from the start.
        case full

        /// The choice as Settings names it.
        public var label: String {
            switch self {
            case .gentle: return "Gently, on the efficiency cores"
            case .gentleUntilIdle: return "Gently, full speed when the Mac is idle"
            case .full: return "Full speed"
            }
        }
    }

    /// The pace the user chose.
    public var mode: Mode = .gentleUntilIdle
    /// Minutes without input before `.gentleUntilIdle` speeds up. At least 1.
    public var idleMinutes: Int = 5

    /// The defaults: gentle, full speed after 5 idle minutes.
    public init() {}

    private enum CodingKeys: String, CodingKey { case mode, idleMinutes }

    /// Decodes a pace, giving every missing key its default.
    ///
    /// - Parameter decoder: The decoder.
    /// - Throws: `DecodingError` when a key has the wrong type or
    ///   `idleMinutes` is below 1, as in ``AppSettings``.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProcessingPace()
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? d.mode
        idleMinutes = try c.decodeIfPresent(Int.self, forKey: .idleMinutes) ?? d.idleMinutes
        guard idleMinutes >= 1 else {
            throw DecodingError.dataCorruptedError(forKey: .idleMinutes, in: c,
                                                   debugDescription: "idleMinutes must be at least 1")
        }
    }

    /// Whether to work at full speed now.
    ///
    /// - Parameter idleSeconds: Seconds since the last keyboard or mouse input.
    /// - Returns: `true` for full speed, `false` for the efficiency cores.
    public func fullSpeed(idleSeconds: TimeInterval) -> Bool {
        switch mode {
        case .gentle: return false
        case .full: return true
        case .gentleUntilIdle: return idleSeconds >= TimeInterval(idleMinutes * 60)
        }
    }
}
