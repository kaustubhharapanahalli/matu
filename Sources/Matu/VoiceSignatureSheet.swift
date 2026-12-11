import AVFAudio
import MatuCore
import MatuPlatform
import SwiftUI

// The user's own voice signature, recorded from People ▸ Me. The rules
// (what is kept, how long a recording must be, Me only on the room track)
// live in MatuCore's `VoiceSignature`; this file records, plays and shows.

/// Records the user reading a passage and saves it as a voice sample of Me.
///
/// The microphone is captured by the same `MeetingRecorder` an in-person
/// meeting uses, with its permission check, so there is no second capture or
/// permission path. The recording is embedded by the same voice model the
/// pipeline uses. The newest recording is kept at
/// `~/Library/Application Support/Matu/Voice signature/signature.caf` so the
/// user can hear what Matu learnt; it never leaves the Mac and is deleted by
/// "Forget my voice".
@MainActor @Observable
final class VoiceSignatureSession {
    enum State: Equatable {
        case ready
        case recording
        case learning
        case done
        case failed(String)
    }

    private(set) var state: State = .ready
    private(set) var elapsed: Double = 0
    private(set) var isPlaying = false
    @ObservationIgnored private var recorder: MeetingRecorder?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var playEnd: Task<Void, Never>?

    /// Beside the voice models, under Application Support.
    static var folder: URL {
        FluidVoiceProfiler.defaultModelsRoot.deletingLastPathComponent()
            .appendingPathComponent("Voice signature", isDirectory: true)
    }

    /// The newest recording, for "Play my recording".
    static var playbackFile: URL { folder.appendingPathComponent("signature.caf") }

    /// Where a recording is written while it is made.
    private static var workFolder: URL { folder.appendingPathComponent("recording", isDirectory: true) }

    static var hasRecording: Bool { FileManager.default.fileExists(atPath: playbackFile.path) }

    func start() async {
        guard state != .recording, state != .learning else { return }
        stopPlaying()
        let r = MeetingRecorder()
        do {
            try? FileManager.default.removeItem(at: Self.workFolder)
            try await r.start(mode: .inPerson, folder: Self.workFolder)
        } catch {
            state = .failed(ErrorMessages.message(for: error).detail)
            return
        }
        recorder = r
        elapsed = 0
        state = .recording
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                let t = await r.elapsed
                self?.elapsed = t
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// Stops, embeds and saves. Too short a recording is refused by
    /// `VoiceSignature.enrol` before the model runs.
    func stop(model: AppModel) async {
        guard state == .recording, let r = recorder else { return }
        ticker?.cancel()
        recorder = nil
        state = .learning
        defer { try? FileManager.default.removeItem(at: Self.workFolder) }
        do {
            let result = try await r.stop()
            elapsed = result.duration
            let profiler = FluidVoiceProfiler(modelsFolder: AppModel.voiceModelsFolder)
            try await VoiceSignature.enrol(recording: result.micFile, duration: result.duration,
                                           profiler: profiler, store: PersonaStore(root: model.store.root))
            try? FileManager.default.removeItem(at: Self.playbackFile)
            try FileManager.default.moveItem(at: result.micFile, to: Self.playbackFile)
            model.loadPersonas()
            state = .done
        } catch {
            model.loadPersonas()
            state = .failed(ErrorMessages.message(for: error).detail)
        }
    }

    /// Stops without saving anything.
    func cancel() async {
        ticker?.cancel()
        if let r = recorder { _ = try? await r.stop() }
        recorder = nil
        try? FileManager.default.removeItem(at: Self.workFolder)
        state = .ready
        elapsed = 0
    }

    func reset() { if state != .recording, state != .learning { state = .ready; elapsed = 0 } }

    /// Removes Me's voice samples and the kept recording.
    func forget(model: AppModel) {
        stopPlaying()
        _ = model.changeBook { $0 = VoiceSignature.forget(in: $0) }
        try? FileManager.default.removeItem(at: Self.folder)
    }

    func togglePlay() {
        if isPlaying { stopPlaying(); return }
        guard let p = try? AVAudioPlayer(contentsOf: Self.playbackFile) else { return }
        player = p
        p.play()
        isPlaying = true
        let length = p.duration
        playEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length + 0.1))
            if !Task.isCancelled { self?.isPlaying = false }
        }
    }

    func stopPlaying() {
        playEnd?.cancel()
        player?.stop()
        player = nil
        isPlaying = false
    }
}

/// The voice part of People ▸ Me: what Matu knows of the user's voice, and
/// the buttons to record, hear and forget it.
struct MeVoiceSection<Fallback: View>: View {
    let model: AppModel
    let card: PersonVoiceCard
    /// The tagged-line play row, used when no recording is kept.
    @ViewBuilder let fallbackPlay: () -> Fallback

    @ViewState private var session = VoiceSignatureSession()
    @ViewState private var recording = false
    @ViewState private var confirmForget = false

    private var busy: Bool { model.recorder.phase != .idle || model.personas.loadError != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text("On calls, your microphone track is you. In-person recordings hear the whole room, "
                 + "so Matu needs a sample of your voice to tell your lines apart.")
                .rosText(.s, .muted).fixedSize(horizontal: false, vertical: true)
            if let setup = RosterPrompt.setupTitle(model.voiceRecognition) {
                HStack(spacing: Ros.space(.s2)) {
                    Button(setup) { Task { await model.setUpVoiceRecognition() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(model.voiceModelsDownloading)
                        .help("Downloads the voice models only when you click (about 22 MB), then turns on Recognise voices.")
                    if model.voiceModelsDownloading { ProgressView().controlSize(.small) }
                }
            } else if card.samples == 0 {
                Button("Record my voice…") { session.reset(); recording = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
                    .help("Read a short passage aloud, about 20 seconds")
            } else {
                Text(summary).rosText(.s).fixedSize(horizontal: false, vertical: true)
                if VoiceSignatureSession.hasRecording {
                    Button { session.togglePlay() } label: {
                        Label(session.isPlaying ? "Stop" : "Play a sample",
                              systemImage: session.isPlaying ? "stop.fill" : "play.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Plays your newest recording, so you can check it is your voice")
                } else {
                    fallbackPlay()
                }
                HStack(spacing: Ros.space(.s2)) {
                    Button("Record again…") { session.reset(); recording = true }
                        .buttonStyle(QuietButtonStyle(size: .s))
                        .disabled(busy)
                    Button("Forget my voice") { confirmForget = true }
                        .buttonStyle(QuietButtonStyle(size: .s))
                        .disabled(model.personas.loadError != nil)
                }
            }
        }
        .onDisappear { session.stopPlaying() }
        .sheet(isPresented: $recording) { VoiceSignatureSheet(model: model, session: session) { recording = false } }
        .confirmationDialog("Forget your voice?", isPresented: $confirmForget) {
            Button("Forget", role: .destructive) { session.forget(model: model) }
        } message: {
            Text("Matu removes every sample of your voice and the recording kept for playback. "
                 + "In-person recordings will no longer name your lines until you record again.")
        }
    }

    private var summary: String {
        let recordings = VoiceSignature.recordings(in: model.personas.book)
        let tagged = card.samples - recordings
        var parts: [String] = []
        if recordings > 0 { parts.append("\(recordings) \(recordings == 1 ? "recording" : "recordings") of you") }
        if tagged > 0 { parts.append("\(tagged) tagged \(tagged == 1 ? "line" : "lines")") }
        return "\(card.samples) \(card.samples == 1 ? "sample" : "samples"): " + parts.joined(separator: " and ")
    }
}

/// Read a passage aloud; Matu keeps the voice as a sample of Me.
struct VoiceSignatureSheet: View {
    let model: AppModel
    let session: VoiceSignatureSession
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s4)) {
            Text("Record your voice").rosText(.l, semibold: true)
            Text("Read this aloud at your usual pace, the way you would speak in a meeting. "
                 + "It takes about \(Int(VoiceSignature.suggestedSeconds)) seconds.")
                .rosText(.s, .muted).fixedSize(horizontal: false, vertical: true)
            Text(VoiceSignature.passage)
                .rosText(.m).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Ros.space(.s3))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ros(.band), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            status
            HStack(spacing: Ros.space(.s2)) {
                Text(TimeDisplay.elapsed(session.elapsed)).rosText(.m).monospacedDigit()
                Spacer()
                switch session.state {
                case .ready, .failed:
                    Button("Cancel") { close() }.buttonStyle(QuietButtonStyle(size: .m))
                    Button { Task { await session.start() } } label: { Label("Record", systemImage: "record.circle") }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                case .recording:
                    Button("Cancel") { Task { await session.cancel(); close() } }.buttonStyle(QuietButtonStyle(size: .m))
                    Button { Task { await session.stop(model: model) } } label: { Label("Stop", systemImage: "stop.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                case .learning:
                    ProgressView().controlSize(.small)
                case .done:
                    Button("Done") { close() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Ros.space(.s6))
        .frame(width: 460)
        .background(Color.ros(.page))
        .interactiveDismissDisabled(session.state == .recording || session.state == .learning)
    }

    @ViewBuilder private var status: some View {
        switch session.state {
        case .ready:
            Text("Nothing is recorded until you click Record. The recording stays on this Mac.")
                .rosText(.xs, .muted).fixedSize(horizontal: false, vertical: true)
        case .recording:
            Text(session.elapsed < VoiceSignature.minimumSeconds
                 ? "Recording. Keep reading; Matu needs at least \(Int(VoiceSignature.minimumSeconds)) seconds."
                 : "Recording. Click Stop when you reach the end.")
                .rosText(.xs, .muted)
        case .learning:
            Text("Learning your voice…").rosText(.xs, .muted)
        case .done:
            Text("Matu now knows your voice. In-person recordings will name your lines \(model.personas.book.me.name).")
                .rosText(.xs).fixedSize(horizontal: false, vertical: true)
        case .failed(let why):
            Text(why).rosText(.xs, .badInk).fixedSize(horizontal: false, vertical: true)
        }
    }
}
