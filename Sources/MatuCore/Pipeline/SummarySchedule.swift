import Foundation

/// When Matu writes a summary after transcription has finished.
///
/// Why it exists (decided 2026-12-09): loading the summary model takes about
/// 17 GB on the default model. Measured on a 32 GB Mac with other apps open,
/// summarising pushed about 14 GB into swap, sent memory pressure to critical
/// for seconds and stalled the user's other apps for up to 870 ms. Waiting for
/// a moment the user chose, and for free memory, keeps the Mac usable.
public struct SummarySchedule: Codable, Hashable, Sendable {
    /// Which moment the summary waits for.
    public enum When: String, Codable, CaseIterable, Hashable, Sendable {
        /// As soon as the transcript is ready.
        case rightAway
        /// Once the Mac has had no keyboard or mouse input for `idleMinutes`.
        case whenIdle
        /// From `startMinute` until midnight.
        case afterTime
        /// From `startMinute` to `endMinute`, crossing midnight if the end is
        /// earlier than the start.
        case betweenTimes

        /// The choice as Settings names it.
        public var label: String {
            switch self {
            case .rightAway: return "Right after transcription"
            case .whenIdle: return "When the Mac is idle"
            case .afterTime: return "After a set time"
            case .betweenTimes: return "Between two times"
            }
        }
    }

    /// Which moment the summary waits for.
    public var when: When = .rightAway
    /// Minutes without input that count as idle, for `.whenIdle`. At least 1.
    public var idleMinutes: Int = 5
    /// Start of the allowed time, in minutes after midnight (0–1439).
    public var startMinute: Int = 18 * 60
    /// End of the allowed time for `.betweenTimes`, in minutes after midnight
    /// (0–1439). Equal to `startMinute` means any time.
    public var endMinute: Int = 8 * 60
    /// Also wait until the model fits in free memory, so loading it does not
    /// push the user's apps into swap. On by default.
    public var waitForMemory: Bool = true

    /// The defaults: summarise right away, but wait for free memory.
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case when, idleMinutes, startMinute, endMinute, waitForMemory
    }

    /// Decodes a schedule, giving every missing key its default.
    ///
    /// - Parameter decoder: The decoder.
    /// - Throws: `DecodingError` when a key has the wrong type, a time is
    ///   outside 0–1439, or `idleMinutes` is below 1. A damaged value is an
    ///   error rather than a silent reset, as in ``AppSettings``.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SummarySchedule()
        when = try c.decodeIfPresent(When.self, forKey: .when) ?? d.when
        idleMinutes = try c.decodeIfPresent(Int.self, forKey: .idleMinutes) ?? d.idleMinutes
        startMinute = try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? d.startMinute
        endMinute = try c.decodeIfPresent(Int.self, forKey: .endMinute) ?? d.endMinute
        waitForMemory = try c.decodeIfPresent(Bool.self, forKey: .waitForMemory) ?? d.waitForMemory
        guard idleMinutes >= 1 else {
            throw DecodingError.dataCorruptedError(forKey: .idleMinutes, in: c,
                                                   debugDescription: "idleMinutes must be at least 1")
        }
        for (key, value) in [(CodingKeys.startMinute, startMinute), (.endMinute, endMinute)]
            where !(0..<Self.minutesPerDay).contains(value) {
            throw DecodingError.dataCorruptedError(forKey: key, in: c,
                                                   debugDescription: "a time must be 0–1439 minutes after midnight")
        }
    }

    static let minutesPerDay = 24 * 60

    /// Whether to summarise now.
    ///
    /// The time rule is checked first, then memory, so the reason shown names
    /// what the user chose before what the Mac lacks.
    ///
    /// - Parameters:
    ///   - conditions: The clock, idle time and memory right now.
    ///   - calendar: The calendar whose time zone reads the clock.
    /// - Returns: `.go`, or `.wait` with a sentence for the meeting's status.
    public func decision(_ conditions: SystemConditions, calendar: Calendar = .current) -> SummaryDecision {
        let parts = calendar.dateComponents([.hour, .minute], from: conditions.now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        switch when {
        case .rightAway:
            break
        case .whenIdle:
            if conditions.idleSeconds < TimeInterval(idleMinutes * 60) {
                let unit = idleMinutes == 1 ? "minute" : "minutes"
                return .wait("Waiting until the Mac has been idle for \(idleMinutes) \(unit)")
            }
        case .afterTime:
            if minute < startMinute { return .wait("Waiting until \(Self.clock(startMinute))") }
        case .betweenTimes:
            let inside: Bool
            if startMinute == endMinute {
                inside = true
            } else if startMinute < endMinute {
                inside = minute >= startMinute && minute < endMinute
            } else {
                inside = minute >= startMinute || minute < endMinute
            }
            if !inside { return .wait("Waiting until \(Self.clock(startMinute))") }
        }
        if waitForMemory, let needed = conditions.neededMemory, let available = conditions.availableMemory,
           available < needed {
            return .wait("Waiting for free memory: the model needs \(Self.gigabytes(needed)), "
                + "\(Self.gigabytes(available)) is free")
        }
        return .go
    }

    /// `HH:MM`, 24-hour.
    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// One decimal place, in units of 2^30 bytes.
    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / Double(1 << 30))
    }
}

/// What the Mac looks like right now, as the schedule needs it.
public struct SystemConditions: Hashable, Sendable {
    /// The time now.
    public var now: Date
    /// Seconds since the last keyboard or mouse input.
    public var idleSeconds: TimeInterval
    /// Memory macOS can hand out without swapping, in bytes; `nil` if unknown.
    public var availableMemory: UInt64?
    /// Memory the model takes once loaded, in bytes; `nil` if unknown.
    public var neededMemory: UInt64?

    /// Creates conditions.
    public init(now: Date, idleSeconds: TimeInterval, availableMemory: UInt64?, neededMemory: UInt64?) {
        self.now = now
        self.idleSeconds = idleSeconds
        self.availableMemory = availableMemory
        self.neededMemory = neededMemory
    }
}

/// The schedule's answer.
public enum SummaryDecision: Hashable, Sendable {
    /// Summarise now.
    case go
    /// Not yet; the sentence says what it is waiting for.
    case wait(String)
}
