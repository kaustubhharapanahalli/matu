import AppKit
import MatuCore
import MatuPlatform
import SwiftUI

/// The menu-bar popover: Ready, Recording (the notepad), or After you stop.
struct MenuBarView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s4)) {
            ForEach(model.banners) { b in BannerView(banner: b, model: model) }
            if let e = model.recorder.error {
                MessageView(message: e, model: model, onDismiss: { model.recorder.clearError() })
            }
            switch model.recorder.phase {
            case .idle, .starting: ReadyView(model: model)
            case .recording, .paused, .stopping: RecordingView(model: model, showsNotes: true)
            case .processing: AfterStopView(model: model)
            }
            VStack(spacing: Ros.space(.s3)) {
                Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
                HStack(spacing: Ros.space(.s4)) {
                    Button { open("library") } label: { Label("Library", systemImage: "books.vertical") }
                        .help("Open the library window")
                    Button { open("people") } label: { Label("People", systemImage: "person.2") }
                        .help("Open People")
                    Button { open("settings") } label: { Label("Settings", systemImage: "gearshape") }
                        .help("Open Settings")
                    Spacer()
                    Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power").labelStyle(.iconOnly) }
                        .help("Quit Matu")
                }
                .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(Ros.space(.s4))
        .frame(width: 340)
        .background(Color.ros(.panel))
        .task {
            WindowRouter.shared.openWindow = openWindow
            await model.refreshSuggestions()
        }
    }

    private func open(_ id: String) {
        NSApp.activate()
        openWindow(id: id)
    }
}

/// One app-wide banner (an error or notice), with its action and a dismiss button.
struct BannerView: View {
    let banner: Banner
    let model: AppModel
    var body: some View {
        MessageView(message: banner.message, model: model, onDismiss: { model.dismiss(banner) })
    }
}

/// A user-facing error with its suggested action, if any: an icon and a word,
/// a terracotta rule, and the action as a secondary button.
struct MessageView: View {
    let message: UserMessage
    let model: AppModel
    var meetingID: String?
    var onDismiss: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s1)) {
            HStack(alignment: .top, spacing: Ros.space(.s2)) {
                Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
                Text(message.title).rosText(.m, .badInk, semibold: true)
                Spacer()
                if let onDismiss {
                    Button { onDismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(QuietButtonStyle()).help("Dismiss")
                }
            }
            Text(message.detail).rosText(.s).fixedSize(horizontal: false, vertical: true)
            if let a = message.action {
                Button(a.title) { model.open(a, meetingID: meetingID) }
                    .buttonStyle(SecondaryButtonStyle())
                    .padding(.top, Ros.space(.s1))
            }
        }
        .padding(Ros.space(.s3))
        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        .overlay(alignment: .leading) { Rectangle().fill(Color.ros(.badMark)).frame(width: 2) }
    }
}

/// 1 · Ready: calendar card, the two record buttons, call app and template.
struct ReadyView: View {
    let model: AppModel
    @ViewState private var callAppID: String = ""
    @ViewState private var templateID: String = ""
    @ViewState private var touched = false
    /// The calendar event whose line was dismissed this session.
    @ViewState private var hiddenEvent: String?

    var body: some View {
        let buttons = RecordChoice.buttons(runningCallApps: model.runningCallApps.map(\.name))
        VStack(alignment: .leading, spacing: Ros.space(.s4)) {
            // Recording is why the window is opened, so the buttons come first.
            VStack(spacing: Ros.space(.s2)) {
                ForEach(buttons, id: \.mode) { b in recordButton(b) }
            }
            if let match = model.calendarMatch, hiddenEvent != match.event.id {
                let l = CalendarCardText.lines(match.event, now: Date(), timeZone: .current)
                HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s2)) {
                    Image(systemName: "calendar").foregroundStyle(Color.ros(.muted))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(match.suggestedTitle).rosText(.s, semibold: true).lineLimit(1)
                        Text("\(l.heading) · \(l.detail)").rosText(.xs, .muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { hiddenEvent = match.event.id } label: { Image(systemName: "xmark") }
                        .buttonStyle(QuietButtonStyle(size: .s))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                        .help("Hide this line. Matu still titles the recording from this event.")
                        .accessibilityLabel("Hide calendar event")
                }
            } else if model.calendarMatch == nil, let issue = model.calendarIssue {
                CalendarCalloutView(model: model, callout: CalendarCallout.make(issue))
            }
            VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            if !model.runningCallApps.isEmpty {
                Picker(selection: $callAppID) {
                    Text("All apps").tag("")
                    ForEach(model.runningCallApps, id: \.bundleID) { app in Text(app.label).tag(app.bundleID) }
                } label: { Text("Call audio").rosText(.s, .muted) }
                    .onChange(of: callAppID) { touched = true }
                    .help("Filled in from the call that is running. Change it only if it is wrong.")
            }
            Picker(selection: $templateID) {
                Text(suggestedTemplateLabel).tag("")
                ForEach(model.catalog.all, id: \.id) { t in Text(t.name).tag(t.id) }
            } label: { Text("Template").rosText(.s, .muted) }
                .help("Filled in from the calendar event's title. Change it only if it is wrong.")
            }
            RecentList(model: model)
        }
        .onAppear(perform: prefill)
        .onChange(of: model.runningCallApps.map(\.bundleID)) { prefill() }
    }

    @ViewBuilder private func recordButton(_ b: RecordButton) -> some View {
        let label = HStack(spacing: Ros.space(.s2)) {
            GlyphIcon(glyph: b.mode == .call ? .recordCall : .recordInPerson, size: Theme.Icon.button)
            VStack(alignment: .leading, spacing: 0) {
                Text(b.title)
                Text(b.detail).font(Ros.font(.s)).opacity(0.85)
            }
            Spacer()
            if let k = b.shortcut { Text(k).font(Ros.font(.s)) }
        }
        .frame(maxWidth: .infinity)
        let action = {
            let app = b.mode == .call ? model.runningCallApps.first { $0.bundleID == callAppID } : nil
            Task { await model.startRecording(mode: b.mode, callApp: app, templateID: templateID.isEmpty ? nil : templateID) }
        }
        Group {
            if b.isDetected {
                Button(action: action) { label }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button(action: action) { label }.buttonStyle(OutlineButtonStyle())
            }
        }
        .disabled(model.recorder.phase != .idle)
        .accessibilityLabel(b.title + ", " + b.detail)
    }

    private var suggestedTemplateLabel: String {
        if let m = model.calendarMatch, let t = model.catalog.template(m.templateID) { return "\(t.name) (from title)" }
        let d = model.catalog.template(model.settings.defaultTemplateID)?.name ?? "Default"
        return "\(d) (default)"
    }

    private func prefill() {
        guard !touched else { return }
        callAppID = model.runningCallApps.first?.bundleID ?? ""
    }
}

/// The three newest meetings, listed in the menu-bar window.
struct RecentList: View {
    let model: AppModel
    var body: some View {
        let recent = Array(model.listing.meetings.prefix(3))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                SectionLabel(text: "Recent")
                ForEach(recent, id: \.id) { m in
                    Button {
                        model.selectedMeetingID = m.id
                        WindowRouter.shared.open("library")
                    } label: {
                        HStack {
                            Text(m.title).rosText(.s).lineLimit(1)
                            Spacer()
                            Text(LibraryGrouper(clock: SystemClock(), timeZone: .current).dayLabel(for: m.createdAt))
                                .rosText(.xs, .muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// 2 · Recording: timer, levels, controls; the notes editor when inside the popover.
struct RecordingView: View {
    let model: AppModel
    var showsNotes: Bool
    @ViewState private var copied = false

    var body: some View {
        let r = model.recorder
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            HStack(spacing: Ros.space(.s2)) {
                if r.phase == .paused {
                    StatePill(state: .pending).accessibilityLabel("Paused")
                } else {
                    RecordingDot()
                }
                Text(TimeDisplay.elapsed(r.elapsed)).font(Ros.font(.xl, semibold: true).monospacedDigit())
                    .foregroundStyle(Color.ros(.text))
                Spacer()
                LevelBar(label: "Me", level: r.levels.mic)
                if let s = r.levels.system { LevelBar(label: "Others", level: s) }
            }
            if let m = r.meeting {
                Text(m.title).rosText(.m, semibold: true).lineLimit(1)
            }
            if showsNotes {
                NotesEditor(model: model).frame(height: 160)
            } else {
                Button("Show notepad") { NotepadPanel.shared.show() }.buttonStyle(QuietButtonStyle())
            }
            HStack(spacing: Ros.space(.s2)) {
                Button { r.addMark() } label: {
                    HStack(spacing: Ros.space(.s1)) {
                        GlyphIcon(glyph: .mark)
                        Text("Mark")
                        Text("⌘⇧M").foregroundStyle(Color.ros(.muted))
                    }
                }
                .buttonStyle(OutlineButtonStyle())
                .help("Mark this moment, so the summary can find this part of the transcript")
                Spacer()
                if r.phase == .paused {
                    Button("Resume") { Task { await r.resume() } }.buttonStyle(OutlineButtonStyle())
                } else {
                    Button("Pause") { Task { await r.pause() } }.buttonStyle(OutlineButtonStyle())
                        .disabled(r.phase != .recording)
                }
                Button("Stop") { Task { await model.stopRecording() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!r.phase.isCapturing)
            }
            HStack {
                if let t = r.meeting?.templateID, let name = model.catalog.template(t)?.name {
                    Text("Template: \(name)").rosText(.xs, .muted)
                }
                Spacer()
                Button(copied ? "Copied" : "Copy consent message") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.consentText, forType: .string)
                    copied = true
                }
                .buttonStyle(QuietButtonStyle())
            }
            if let e = r.notesSaveError {
                Label { Text("Notes not saved yet: \(e)").rosText(.xs, .badInk) } icon: {
                    Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
                }
            }
        }
    }
}

/// An input level meter: the guide's muted fill on a band track.
struct LevelBar: View {
    let label: String
    let level: Float
    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.ros(.band))
                    Capsule().fill(Color.ros(.muted)).frame(width: g.size.width * CGFloat(max(0, min(1, level))))
                }
            }
            .frame(width: 44, height: 5)
            Text(label).rosText(.xs, .muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) level")
        .accessibilityValue("\(Int(max(0, min(1, level)) * 100)) percent")
    }
}

/// The notes text with its time gutter, shared by the popover and the floating panel.
struct NotesEditor: View {
    let model: AppModel
    var body: some View {
        NotepadTextView(text: model.recorder.notepad.text, gutter: model.recorder.notepad.gutter) {
            model.recorder.editNotes($0)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.ros(.line)).frame(width: Theme.Stroke.hairline)
                .padding(.leading, NotepadTextView.gutterWidth - Theme.Stroke.hairline)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small).stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
        .overlay(alignment: .topLeading) {
            if model.recorder.notepad.text.isEmpty {
                Text("Your notes").rosText(.m, .muted).padding(.leading, NotepadTextView.gutterWidth + 5).padding(.top, Ros.space(.s2))
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The floating notepad window's content.
struct NotepadView: View {
    let model: AppModel
    @ViewState private var pinned = NotepadPanel.shared.isPinned

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            HStack {
                Spacer()
                Toggle(isOn: $pinned) { Image(systemName: pinned ? "pin.fill" : "pin") }
                    .toggleStyle(.button).help("Float above other windows")
                    .onChange(of: pinned) { NotepadPanel.shared.isPinned = pinned }
            }
            if model.recorder.phase.isCapturing || model.recorder.phase == .stopping {
                RecordingView(model: model, showsNotes: false)
                NotesEditor(model: model)
            } else {
                Text("Not recording").rosText(.s, .muted)
                    .help("Notes typed while not recording have no time.")
                NotesEditor(model: model)
                    .help("The time beside each line is when you typed it.")
            }
        }
        .padding(Ros.space(.s3))
        .frame(minWidth: 300, minHeight: 360)
        .background(Color.ros(.panel))
    }
}

/// 3 · After you stop: the processing steps, each with an icon and a word.
struct AfterStopView: View {
    let model: AppModel
    var body: some View {
        let m = model.recorder.lastStopped
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text(m?.title ?? "Processing").rosText(.m, semibold: true)
            let current = m.flatMap { try? model.store.load(id: $0.id) } ?? m
            ForEach(ProcessingSteps.steps(status: current?.status ?? .transcribing, duration: current?.duration ?? 0,
                                          hasTranscript: current.map { model.hasTranscript($0.id) } ?? false),
                    id: \.title) { step in
                HStack(spacing: Ros.space(.s2)) {
                    stepIcon(step.state).frame(width: 16)
                    Text(step.title).rosText(.s, role(step.state))
                    Spacer()
                    Text(word(step.state)).rosText(.xs, role(step.state))
                }
            }
        }
        .help("A notification appears when it is ready. If the model server is off, the transcript is still saved.")
    }

    @ViewBuilder private func stepIcon(_ s: ProcessingStep.State) -> some View {
        switch s {
        case .done: Image(systemName: "checkmark.circle").foregroundStyle(Color.ros(.goodMark))
        case .active: ProgressView().controlSize(.small).scaleEffect(0.6)
        case .pending: Image(systemName: "clock").foregroundStyle(Color.ros(.pendingMark))
        case .failed: Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
        }
    }

    private func role(_ s: ProcessingStep.State) -> ColorRole {
        switch s {
        case .done: return .goodInk
        case .active: return .text
        case .pending: return .pendingInk
        case .failed: return .badInk
        }
    }

    private func word(_ s: ProcessingStep.State) -> String {
        switch s {
        case .done: return "Done"
        case .active: return "Working"
        case .pending: return "Waiting"
        case .failed: return "Failed"
        }
    }
}

/// The calendar callout in the recorder: why titles are not filled in, and a
/// button the user clicks to fix it. Nothing here asks for access on its own.
struct CalendarCalloutView: View {
    let model: AppModel
    let callout: CalendarCallout

    var body: some View {
        Callout(leadIn: callout.leadIn, text: callout.body, fill: .raised) {
            if let title = callout.actionTitle, let action = callout.action {
                Button(title) {
                    switch action {
                    case .allowAccess: Task { await model.requestCalendarAccess() }
                    case .openSystemSettings: model.open(.openCalendarSettings)
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}
