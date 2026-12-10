import Foundation

/// Where the recorder is: idle → starting → recording ⇄ paused → stopping →
/// processing → idle.
public enum RecorderPhase: String, Hashable, Sendable, CaseIterable {
    case idle
    /// Creating the meeting folder and asking the recorder to start.
    case starting
    case recording
    case paused
    /// Waiting for the recorder to close its files.
    case stopping
    /// The pipeline is transcribing and summarising.
    case processing

    /// Whether audio capture is running or paused (the menu-bar icon is red).
    public var isCapturing: Bool { self == .recording || self == .paused }

    /// Whether a new recording may start.
    public var canStart: Bool { self == .idle }
}

/// What happens to the recorder.
public enum RecorderEvent: String, Hashable, Sendable, CaseIterable {
    /// The user asked to start.
    case start
    /// The recorder started.
    case started
    /// Starting failed (permission, no microphone…).
    case startFailed
    case pause
    case resume
    /// The user asked to stop, or capture failed and must stop.
    case stop
    /// The recorder closed its files; processing begins.
    case stopped
    /// Stopping failed; nothing to process.
    case stopFailed
    /// The pipeline finished (ready or failed).
    case processed
}

/// A transition that the state machine refuses.
public enum RecorderTransitionError: Error, Equatable, Sendable {
    case invalid(from: RecorderPhase, event: RecorderEvent)
}

/// The recorder's state machine. Pure: the app calls the recorder and the
/// pipeline, and reports what happened here.
public enum RecorderStateMachine {
    /// The phase after `event`.
    /// - Parameters:
    ///   - phase: The current phase.
    ///   - event: What happened.
    /// - Returns: The next phase.
    /// - Throws: `RecorderTransitionError.invalid` for any event the phase
    ///   does not accept (for example `pause` while idle, or a second
    ///   `start` while recording). The phase is never changed silently.
    public static func next(_ phase: RecorderPhase, on event: RecorderEvent) throws -> RecorderPhase {
        switch (phase, event) {
        case (.idle, .start): return .starting
        case (.starting, .started): return .recording
        case (.starting, .startFailed): return .idle
        case (.recording, .pause): return .paused
        case (.paused, .resume): return .recording
        case (.recording, .stop), (.paused, .stop): return .stopping
        case (.stopping, .stopped): return .processing
        case (.stopping, .stopFailed): return .idle
        case (.processing, .processed): return .idle
        default: throw RecorderTransitionError.invalid(from: phase, event: event)
        }
    }
}

// MARK: - Processing steps

/// One line of the "After you stop" card.
public struct ProcessingStep: Hashable, Sendable {
    /// Where the step is: not started, under way, finished or failed.
    public enum State: String, Hashable, Sendable {
        case pending, active, done, failed
    }

    /// The step's name.
    public var title: String
    /// Where the step is.
    public var state: State

    /// Creates a step; every parameter sets the property of the same name.
    public init(title: String, state: State) {
        self.title = title
        self.state = state
    }
}

/// The steps shown after a recording stops, derived from the meeting status.
public enum ProcessingSteps {
    /// - Parameters:
    ///   - status: The meeting's status from the pipeline.
    ///   - duration: Saved audio length, in seconds.
    ///   - hasTranscript: For `.failed`: whether a transcript was saved,
    ///     which tells which step failed.
    /// - Returns: Four steps: saved audio, transcribing, label & merge,
    ///   summarise. Steps after a failed one stay pending.
    public static func steps(status: MeetingStatus, duration: Double, hasTranscript: Bool) -> [ProcessingStep] {
        let titles = ["Saved audio · \(TimeDisplay.minutes(duration))",
                      "Transcribing on device…",
                      "Label speakers & merge",
                      "Summarise with your notes"]
        let states: [ProcessingStep.State]
        switch status {
        case .recording: states = [.done, .active, .pending, .pending]
        case .transcribing: states = [.done, .active, .pending, .pending]
        case .waitingToSummarize: states = [.done, .done, .done, .pending]
        case .summarizing: states = [.done, .done, .done, .active]
        case .ready: states = [.done, .done, .done, .done]
        case .failed: states = hasTranscript ? [.done, .done, .done, .failed] : [.done, .failed, .pending, .pending]
        }
        return zip(titles, states).map { ProcessingStep(title: $0, state: $1) }
    }

    /// The steps on the meeting page while it is processed: Transcribe, Find
    /// voices (only when Recognise voices is on), Summarise.
    ///
    /// Why a second list: the menu bar shows the pipeline's own four stages;
    /// the page shows what the user waits for, and says when the transcript
    /// can already be read.
    /// - Parameters:
    ///   - status: The meeting's status.
    ///   - hasTranscript: Whether a transcript is saved.
    ///   - findsVoices: Whether voices are split on this run.
    /// - Returns: Two or three steps; steps after a failed one stay pending.
    public static func pageSteps(status: MeetingStatus, hasTranscript: Bool, findsVoices: Bool) -> [ProcessingStep] {
        let t: ProcessingStep.State, s: ProcessingStep.State
        switch status {
        case .recording, .transcribing: (t, s) = (.active, .pending)
        case .waitingToSummarize: (t, s) = (.done, .pending)
        case .summarizing: (t, s) = (.done, .active)
        case .ready: (t, s) = (.done, .done)
        case .failed: (t, s) = hasTranscript ? (.done, .failed) : (.failed, .pending)
        }
        var out = [ProcessingStep(title: "Transcribe", state: t)]
        if findsVoices { out.append(ProcessingStep(title: "Find voices", state: t == .done ? .done : .pending)) }
        out.append(ProcessingStep(title: "Summarise", state: s))
        return out
    }
}
