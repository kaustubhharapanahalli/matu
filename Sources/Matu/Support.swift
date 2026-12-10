import AppKit
import AVFoundation
import Carbon.HIToolbox
import MatuCore
import Observation
import SwiftUI

// MARK: - Windows

/// Opens the app's windows from anywhere (menu, hot keys, error actions) and
/// brings the app forward, since a menu-bar app is never active by itself.
@MainActor
final class WindowRouter {
    static let shared = WindowRouter()
    var openWindow: OpenWindowAction?

    func open(_ id: String) {
        NSApp.activate()
        openWindow?(id: id)
    }
}

/// Puts Matu in the app switcher and the Dock while one of its ordinary
/// windows is open, and takes it out when the last closes (`AppPresence`).
@MainActor
final class AppSwitcherPresence {
    static let shared = AppSwitcherPresence()
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let names: [Notification.Name] = [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                                          NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                                          NSWindow.didDeminiaturizeNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                // After a close the window is still visible; look once it has gone.
                DispatchQueue.main.async { MainActor.assumeIsolated { AppSwitcherPresence.shared.update() } }
            }
        }
        update()
    }

    func update() {
        let windows = NSApp.windows.map {
            AppPresence.WindowInfo(isVisible: $0.isVisible || $0.isMiniaturized,
                                   isTitled: $0.styleMask.contains(.titled),
                                   isPanel: $0 is NSPanel, isSheet: $0.isSheet)
        }
        let policy: NSApplication.ActivationPolicy = AppPresence.inAppSwitcher(windows) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if policy == .regular { NSApp.activate() }
    }
}

// MARK: - Global shortcuts

/// ⌘⇧R (start or stop) and ⌘⇧M (Mark), registered with Carbon so they work
/// while another app, such as the call, is in front. Needs no permission.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [EventHotKeyRef?] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handlerInstalled = false

    func register(toggleRecording: @escaping () -> Void, mark: @escaping () -> Void) {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        actions = [1: toggleRecording, 2: mark]
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            Task { @MainActor in HotKeys.shared.actions[n]?() }
            return noErr
        }, 1, &spec, nil, nil)
        let mods = UInt32(cmdKey | shiftKey)
        for (n, key) in [(UInt32(1), kVK_ANSI_R), (UInt32(2), kVK_ANSI_M)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x4D4E5453), id: n),
                                GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
        }
    }
}

// MARK: - Notepad panel

/// The floating notepad. Closing it hides the panel; the recording goes on
/// and the menu-bar item reopens it with the notes intact.
@MainActor
final class NotepadPanel: NSObject, NSWindowDelegate {
    static let shared = NotepadPanel()
    private var panel: NSPanel?
    @AppStorage("notepadPinned") private var pinned = true

    var isPinned: Bool {
        get { pinned }
        set { pinned = newValue; panel?.level = newValue ? .floating : .normal }
    }

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 420),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.title = "Matu — notes"
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: NotepadView(model: AppModel.shared))
            p.delegate = self
            p.center()
            panel = p
        }
        panel?.level = pinned ? .floating : .normal
        panel?.makeKeyAndOrderFront(nil)
    }

    func hide() { panel?.orderOut(nil) }
}

// MARK: - Playback

/// Plays `mic.caf` and `system.caf` together, with per-track volume for the
/// Both / Me / Others switch.
@MainActor @Observable
final class AudioPlayback {
    private var mic: AVAudioPlayer?
    private var system: AVAudioPlayer?
    private(set) var meetingID: String?
    private(set) var loadError: String?
    var track: PlaybackTrack = .both { didSet { applyVolumes() } }
    var speed: Float = 1 { didSet { [mic, system].forEach { $0?.rate = speed } } }
    private(set) var position: Double = 0
    private var timer: Timer?
    /// Where a clip ends; playback pauses there. `nil` plays to the end.
    private var stopAt: Double?
    /// The clip playing now, so a view can show Stop while it plays.
    private(set) var playingClip: VoiceClip?

    var duration: Double { max(mic?.duration ?? 0, system?.duration ?? 0) }
    var isPlaying: Bool { mic?.isPlaying == true || system?.isPlaying == true }
    var hasAudio: Bool { mic != nil || system != nil }

    func load(meetingID: String, store: MeetingStore) {
        guard meetingID != self.meetingID else { return }
        stop()
        self.meetingID = meetingID
        loadError = nil
        func player(_ f: MeetingFile) -> AVAudioPlayer? {
            guard let url = try? store.url(for: f, meetingID: meetingID),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            do {
                let p = try AVAudioPlayer(contentsOf: url)
                p.enableRate = true
                p.prepareToPlay()
                return p
            } catch {
                loadError = "\(f.fileName) could not be opened: \(error.localizedDescription)"
                return nil
            }
        }
        mic = player(.micAudio)
        system = player(.systemAudio)
        if mic == nil && system == nil && loadError == nil { loadError = "No audio is kept for this meeting." }
        applyVolumes()
    }

    private func applyVolumes() {
        let v = track.volumes
        mic?.volume = v.mic
        system?.volume = v.system
    }

    /// Plays one clip on its track, then pauses at its end.
    func play(_ clip: VoiceClip, store: MeetingStore) {
        load(meetingID: clip.meetingID, store: store)
        track = clip.track
        play(from: clip.start)
        stopAt = clip.end
        playingClip = clip
    }

    func play(from time: Double? = nil) {
        stopAt = nil
        if let t = time { seek(t) }
        let start = (mic ?? system)?.deviceCurrentTime ?? 0
        [mic, system].forEach { $0?.rate = speed; $0?.play(atTime: start + 0.05) }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.position = self.mic?.currentTime ?? self.system?.currentTime ?? 0
                if let end = self.stopAt, self.position >= end { self.pause() }
            }
        }
    }

    func pause() {
        [mic, system].forEach { $0?.pause() }
        playingClip = nil
        timer?.invalidate()
    }

    func seek(_ t: Double) {
        let clamped = max(0, min(t, duration))
        [mic, system].forEach { $0?.currentTime = clamped }
        position = clamped
    }

    func stop() {
        pause()
        mic = nil
        system = nil
        meetingID = nil
        position = 0
    }
}

// MARK: - View state

/// SwiftUI's `State` property wrapper under another name. The macOS 27 SDK
/// declares a `@State` macro whose plugin ships only with Xcode, so with the
/// Command Line Tools alone `@State` fails to expand. Naming the wrapper type
/// directly avoids the macro and behaves the same.
typealias ViewState = SwiftUI.State
