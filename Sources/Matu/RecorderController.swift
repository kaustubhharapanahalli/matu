import AppKit
import Foundation
import MatuCore
import MatuPlatform
import Observation

/// Drives `MeetingRecorder` through `RecorderStateMachine`, owns the notepad
/// text while recording, and saves notes on the debouncer's schedule.
@MainActor @Observable
final class RecorderController {
    private(set) var phase: RecorderPhase = .idle
    private(set) var meeting: Meeting?
    private(set) var notepad = NotepadModel()
    private(set) var elapsed: Double = 0
    private(set) var levels = AudioLevels(mic: 0, system: nil)
    private(set) var error: UserMessage?
    private(set) var notesSaveError: String?
    /// Status of the last meeting after stop, for the "After you stop" view.
    private(set) var lastStopped: Meeting?

    private let recorder = MeetingRecorder()
    private var store: MeetingStore?
    private var debouncer = (try? SaveDebouncer()) ?? (try! SaveDebouncer(quiet: 1.5, maxWait: 10))
    private var ticker: Task<Void, Never>?

    init() {
        recorder.onFailure = { [weak self] failure in
            Task { @MainActor in
                self?.error = ErrorMessages.message(for: failure)
            }
        }
    }

    func clearError() { error = nil }

    /// Applies an event; an invalid one is shown, never applied.
    @discardableResult
    private func apply(_ event: RecorderEvent) -> Bool {
        do {
            phase = try RecorderStateMachine.next(phase, on: event)
            return true
        } catch {
            self.error = ErrorMessages.message(for: error)
            return false
        }
    }

    /// Creates the meeting and its folder, then starts capture.
    func start(mode: CaptureMode, callApp: CallApp?, match: CalendarMatch?, templateID: String?,
               store: MeetingStore, showNotepad: Bool) async {
        guard apply(.start) else { return }
        error = nil
        notesSaveError = nil
        lastStopped = nil
        let title = match?.suggestedTitle ?? (mode == .call ? (callApp.map { "\($0.name) call" } ?? "Call") : "Meeting")
        let m = Meeting(title: title, mode: mode, status: .recording, templateID: templateID,
                        attendees: match?.attendees, calendarEventID: match?.event.id)
        let folder: URL
        do {
            folder = try store.create(m)
        } catch {
            apply(.startFailed)
            self.error = ErrorMessages.message(for: error)
            return
        }
        recorder.callApp = mode == .call ? callApp : nil
        do {
            try await recorder.start(mode: mode, folder: folder)
        } catch {
            apply(.startFailed)
            self.error = ErrorMessages.message(for: error)
            Self.discardEmptyFolder(folder)
            return
        }
        self.store = store
        meeting = m
        notepad = NotepadModel()
        elapsed = 0
        apply(.started)
        startTicker()
        if showNotepad { NotepadPanel.shared.show() }
    }

    /// Removes a folder that holds nothing but `meeting.json` (start failed
    /// before audio was written); anything else is left in place.
    static func discardEmptyFolder(_ folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        if names.allSatisfy({ $0 == MeetingFile.meetingJSON.fileName || $0.hasPrefix(".") }) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    func pause() async {
        guard apply(.pause) else { return }
        await recorder.pause()
    }

    func resume() async {
        guard phase == .paused else { apply(.resume); return }
        do {
            try await recorder.resume()
            apply(.resume)
        } catch {
            self.error = ErrorMessages.message(for: error)
        }
    }

    /// Stops capture and saves duration and notes.
    /// - Returns: The meeting id to process, or `nil` when stop failed.
    func stop() async -> String? {
        guard apply(.stop) else { return nil }
        ticker?.cancel()
        let result: RecordingResult
        do {
            result = try await recorder.stop()
        } catch {
            apply(.stopFailed)
            self.error = ErrorMessages.message(for: error)
            // The audio up to the failure is on disk: keep the recorded
            // length (the last tick, frozen at the failure) and the notes.
            if let m = meeting, let store {
                let failed = FailedRecording.meeting(m, recordedSeconds: elapsed,
                                                     reason: ErrorMessages.message(for: error).title)
                do { try store.save(failed) } catch { self.error = ErrorMessages.message(for: error) }
                meeting = failed
                saveNotes(force: true)
            }
            meeting = nil
            return nil
        }
        guard var m = meeting, let store else { apply(.stopped); return nil }
        m.duration = result.duration
        elapsed = result.duration
        do { try store.save(m) } catch { self.error = ErrorMessages.message(for: error) }
        saveNotes(force: true)
        meeting = m
        lastStopped = m
        apply(.stopped)
        return m.id
    }

    /// Called by the app once `MeetingPipeline.process` returned or threw.
    func finishedProcessing() {
        if let id = lastStopped?.id, let store, let m = try? store.load(id: id) { lastStopped = m }
        apply(.processed)
        meeting = nil
        notepad = NotepadModel()
    }

    // MARK: Notes

    func editNotes(_ text: String) {
        notepad.edit(to: text, at: phase.isCapturing ? elapsed : nil)
        debouncer.noteEdit(at: Date())
    }

    func addMark() {
        guard phase.isCapturing else { return }
        Task {
            let t = await recorder.elapsed
            notepad.addMark(at: t)
            debouncer.noteEdit(at: Date())
        }
    }

    private func saveNotes(force: Bool = false) {
        guard let m = meeting, let store else { return }
        guard force ? debouncer.isDirty || !notepad.lines.isEmpty : debouncer.shouldSave(now: Date()) else { return }
        let lines = notepad.lines
        do {
            try store.saveNotes(lines, markdown: NotesMarkdown.render(lines, title: m.title), id: m.id)
            debouncer.didSave()
            notesSaveError = nil
        } catch {
            debouncer.didFail(at: Date())
            notesSaveError = ErrorMessages.message(for: error).detail
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                let e = await self.recorder.elapsed
                let l = await self.recorder.levels
                self.elapsed = e
                self.levels = l
                self.saveNotes()
            }
        }
    }
}
