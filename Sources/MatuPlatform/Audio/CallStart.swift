import AppKit
import CoreAudio
import Foundation

/// Noticing that a call has started, so Matu can ask whether to record it.
///
/// The signal is a known call app or browser (``CallAppDetector/known``)
/// starting to use the microphone. A running call app alone is not enough:
/// Slack or Teams stay open all day, and only a call opens the microphone.
///
/// The decision is pure and unit-tested; only ``microphoneUsers()`` reads the
/// system (Core Audio's process list, macOS 14.2 and later).
public enum CallStart {
    /// How long Matu waits before asking about the same app again, so a
    /// call that drops and rejoins does not ask twice.
    public static let cooldown: TimeInterval = 10 * 60

    /// The known app a process belongs to. Browsers use the microphone from a
    /// helper process, such as `com.google.Chrome.helper`, so a bundle ID that
    /// extends a known one after a dot counts as that app.
    ///
    /// - Parameter bundleID: The bundle ID of a process using audio.
    /// - Returns: The app, or `nil` for any other process.
    public static func callApp(forProcess bundleID: String) -> CallApp? {
        CallAppDetector.known.first { bundleID == $0.bundleID || bundleID.hasPrefix($0.bundleID + ".") }
    }

    /// The app to ask about now, if any.
    ///
    /// - Parameters:
    ///   - micUsers: Bundle IDs of processes using the microphone now.
    ///   - previousMicUsers: The same, at the previous check.
    ///   - recorderIdle: `false` while Matu is recording or processing.
    ///   - enabled: The "Ask to record when a call starts" setting.
    ///   - now: The current time.
    ///   - lastAsked: When each app (by its known bundle ID) was last asked about.
    /// - Returns: The first app in ``CallAppDetector/known`` order that started
    ///   using the microphone since the previous check and was not asked about
    ///   within ``cooldown``; `nil` when there is none, when Matu is busy, or
    ///   when the setting is off.
    public static func appToAskAbout(micUsers: [String], previousMicUsers: [String], recorderIdle: Bool,
                                     enabled: Bool, now: Date, lastAsked: [String: Date]) -> CallApp? {
        guard enabled, recorderIdle else { return nil }
        let before = Set(previousMicUsers.compactMap { callApp(forProcess: $0)?.bundleID })
        let started = Set(micUsers.compactMap { callApp(forProcess: $0)?.bundleID }).subtracting(before)
        return CallAppDetector.known.first { app in
            guard started.contains(app.bundleID) else { return false }
            guard let last = lastAsked[app.bundleID] else { return true }
            return now.timeIntervalSince(last) >= cooldown
        }
    }

    /// Bundle IDs of the processes using audio input now, sorted. Processes
    /// without a bundle ID are left out.
    public static func microphoneUsers() -> [String] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id -> String? in
            var running: UInt32 = 0
            guard read(id, kAudioProcessPropertyIsRunningInput, into: &running), running != 0 else { return nil }
            var bundle: Unmanaged<CFString>?
            guard read(id, kAudioProcessPropertyBundleID, into: &bundle),
                  let value = bundle?.takeRetainedValue() as String?, !value.isEmpty else { return nil }
            return value
        }.sorted()
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                into value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) == noErr
        }
    }
}
