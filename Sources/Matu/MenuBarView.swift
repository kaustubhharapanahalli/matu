import AppKit
import MatuCore
import MatuPlatform
import SwiftUI

/// The menu-bar popover: Ready, Recording (the notepad), or After you stop.
struct MenuBarView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s3)) {
            ForEach(model.banners) { b in BannerView(banner: b, model: model) }
            if let e = model.recorder.error {
                MessageView(message: e, model: model, onDismiss: { model.recorder.clearError() })
            }
            switch model.recorder.phase {
            case .idle, .starting: ReadyView(model: model)
            case .recording, .paused, .stopping: RecordingView(model: model, showsNotes: true)
            case .processing: AfterStopView(model: model)
            }
            VStack(spacing: Ros.space(.s2)) {
                Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
                HStack(spacing: Ros.space(.s1)) {
                    FooterButton(title: "Library", icon: .lib, help: "Open the library window") { open("library") }
                    FooterButton(title: "People", icon: .people, help: "Open People") { open("people") }
                    FooterButton(title: "Settings", icon: .gear, help: "Open Settings") { open("settings") }
                    Spacer()
                    FooterButton(title: "Quit", icon: .power, help: "Quit Matu") { NSApp.terminate(nil) }
                }
            }
        }
        // The design's popover pads 10 points and its content 14 more.
        .padding(Ros.space(.s5))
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
    /// Whether the "calendar not connected" line was dismissed this session.
    @ViewState private var hiddenIssue = false

    var body: some View {
        let buttons = RecordChoice.buttons(runningCallApps: model.runningCallApps.map(\.name))
        VStack(alignment: .leading, spacing: Ros.space(.s3)) {
            // Recording is why the window is opened, so the buttons come first.
            VStack(spacing: Ros.space(.s3)) {
                ForEach(buttons, id: \.mode) { b in recordButton(b) }
            }
            VStack(alignment: .leading, spacing: Ros.space(.s3)) {
                if !model.runningCallApps.isEmpty {
                    PickRow(title: "Call audio", value: callAppName,
                            help: "Filled in from the call that is running. Change it only if it is wrong.") {
                        Picker("Call audio", selection: $callAppID) {
                            Text("All apps").tag("")
                            ForEach(model.runningCallApps, id: \.bundleID) { app in Text(app.label).tag(app.bundleID) }
                        }
                        .pickerStyle(.inline)
                    }
                    .onChange(of: callAppID) { touched = true }
                }
                PickRow(title: "Template", value: templateName,
                        help: "Filled in from the calendar event's title. Change it only if it is wrong.") {
                    Picker("Template", selection: $templateID) {
                        Text(suggestedTemplateLabel).tag("")
                        ForEach(model.catalog.all, id: \.id) { t in Text(t.name).tag(t.id) }
                    }
                    .pickerStyle(.inline)
                }
            }
            RecentList(model: model)
            // The calendar is context, not the reason the window is open, so
            // it is one line at the foot that can be hidden for this session.
            if let match = model.calendarMatch, hiddenEvent != match.event.id {
                let l = CalendarCardText.lines(match.event, now: Date(), timeZone: .current)
                CalendarLine(title: match.suggestedTitle, detail: "\(l.heading) · \(l.detail)",
                             hideHelp: "Hide this line. Matu still titles the recording from this event.") {
                    hiddenEvent = match.event.id
                }
            } else if model.calendarMatch == nil, let issue = model.calendarIssue, !hiddenIssue {
                let c = CalendarCallout.make(issue)
                CalendarLine(title: c.leadIn, detail: nil, help: c.body,
                             link: c.lineActionTitle.map { t in (t, { run(c.action) }) },
                             hideHelp: "Hide this line until Matu is opened again.") { hiddenIssue = true }
            }
        }
        .onAppear(perform: prefill)
        .onChange(of: model.runningCallApps.map(\.bundleID)) { prefill() }
    }

    @ViewBuilder private func recordButton(_ b: RecordButton) -> some View {
        // The design: a 15-point line icon, the title at body size and
        // regular weight, the detail at 12 points, the shortcut in mono.
        let label = HStack(spacing: 10) {
            LineIconView(icon: b.mode == .call ? .call : .mic)
            VStack(alignment: .leading, spacing: 0) {
                Text(b.title).font(Ros.font(.m)).frame(minHeight: 20)
                Text(b.detail).font(Ros.font(.xs)).opacity(0.85).frame(minHeight: 17)
            }
            Spacer(minLength: 0)
            if let k = b.shortcut { Text(k).font(Ros.mono(points: 11.5)).opacity(0.8) }
        }
        .frame(maxWidth: .infinity)
        let action = {
            let app = b.mode == .call ? model.runningCallApps.first { $0.bundleID == callAppID } : nil
            Task { await model.startRecording(mode: b.mode, callApp: app, templateID: templateID.isEmpty ? nil : templateID) }
        }
        Button(action: action) { label }
            .buttonStyle(RecordButtonStyle(primary: b.isDetected))
            .disabled(model.recorder.phase != .idle)
        .accessibilityLabel(b.title + ", " + b.detail)
    }

    /// The chosen call app's name alone: the open menu gives the full label.
    private var callAppName: String {
        model.runningCallApps.first { $0.bundleID == callAppID }?.name ?? "All apps"
    }

    private var templateName: String {
        templateID.isEmpty ? suggestedTemplateLabel : model.catalog.template(templateID)?.name ?? suggestedTemplateLabel
    }

    private var suggestedTemplateLabel: String {
        if let m = model.calendarMatch, let t = model.catalog.template(m.templateID) { return "\(t.name) (from title)" }
        let d = model.catalog.template(model.settings.defaultTemplateID)?.name ?? "Default"
        return "\(d) (default)"
    }

    private func run(_ action: CalendarCallout.Action?) {
        switch action {
        case .allowAccess: Task { await model.requestCalendarAccess() }
        case .openSystemSettings: model.open(.openCalendarSettings)
        case nil: break
        }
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
            let days = LibraryGrouper(clock: SystemClock(), timeZone: .current)
            VStack(alignment: .leading, spacing: 0) {
                // The design's heading: 11.5 points, dim, small capitals, no rule.
                Text("RECENT").font(Ros.font(points: 11.5, semibold: true)).tracking(Theme.tracking * 11.5)
                    .foregroundStyle(Color.ros(.dim)).frame(minHeight: 17)
                    .accessibilityAddTraits(.isHeader).accessibilityLabel("Recent")
                ForEach(recent, id: \.id) { m in
                    Button {
                        model.selectedMeetingID = m.id
                        WindowRouter.shared.open("library")
                    } label: {
                        HStack {
                            Text(m.title).rosText(.s).lineLimit(1)
                            Spacer()
                            Text(days.recentLabel(for: m)).font(Ros.font(points: 11)).foregroundStyle(Color.ros(.muted))
                        }
                        .frame(minHeight: 19)
                        .padding(.vertical, 3)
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
/// The calendar as one line: an event Matu matched, or why it cannot read
/// the calendar, with an optional link and a button that hides the line.
struct CalendarLine: View {
    let title: String
    let detail: String?
    var help: String?
    var link: (String, () -> Void)?
    let hideHelp: String
    let onHide: () -> Void

    var body: some View {
        // The design: 12.5-point muted text on the raised colour, a 6-point
        // radius, the link in the accent colour, a 12-point x in a 22-point button.
        HStack(spacing: Ros.space(.s2)) {
            LineIconView(icon: .cal).foregroundStyle(Color.ros(.muted))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(Ros.font(points: 12.5, semibold: detail != nil)).frame(minHeight: 18)
                    .foregroundStyle(Color.ros(detail == nil ? .muted : .text)).lineLimit(1)
                if let detail { Text(detail).rosText(.xs, .muted).lineLimit(1) }
            }
            .help(help ?? "")
            Spacer(minLength: 0)
            if let link {
                Button(action: link.1) { Text(link.0).font(Ros.font(.s)).foregroundStyle(Color.ros(.accent)) }
                    .buttonStyle(.plain).fixedSize()
            }
            Button(action: onHide) {
                LineIconView(icon: .x, size: 12).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Color.ros(.muted))
            .help(hideHelp)
            .accessibilityLabel("Hide calendar line")
        }
        .padding(.horizontal, Ros.space(.s2)).padding(.vertical, 6)
        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
    }
}

/// One setting in the menu bar: the label on the left and the choice on the
/// right as a small bordered menu, the full width of the window.
struct PickRow<Content: View>: View {
    let title: String
    let value: String
    let help: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        // The design: 12.5-point text, the value in a small raised box with
        // a filled ▾, not a chevron.
        HStack(spacing: Ros.space(.s2)) {
            Text(title).font(Ros.font(points: 12.5)).foregroundStyle(Color.ros(.muted))
            Spacer(minLength: Ros.space(.s2))
            Menu {
                content()
            } label: {
                Text("\(value) ▾").font(Ros.font(points: 12.5)).foregroundStyle(Color.ros(.text)).lineLimit(1)
                .padding(.horizontal, Ros.space(.s2)).frame(minHeight: 18)
                .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.ros(.edge), lineWidth: Theme.Stroke.hairline))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(help)
            .accessibilityLabel("\(title): \(value)")
        }
    }
}

/// A footer button in the menu bar: the icon above a small label, with at
/// least a 28-point target.
struct FooterButton: View {
    let title: String
    let icon: LineIcon
    let help: String
    let action: () -> Void
    @ViewState private var hover = false

    var body: some View {
        // The design: a 15-point icon over an 11-point muted label, padded
        // 4 by 8, at least 56 wide, the raised colour on hover.
        Button(action: action) {
            VStack(spacing: 2) {
                LineIconView(icon: icon)
                Text(title).font(Ros.font(points: 11))
            }
            .foregroundStyle(Color.ros(.muted))
            .padding(.vertical, 4).padding(.horizontal, Ros.space(.s2))
            .frame(minWidth: 56, minHeight: 28)
            .background(hover ? Color.ros(.raised) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(title)
    }
}

/// The design's record button: padded 10 by 12, a 6-point radius, filled in
/// the primary colour when its call app is running and the secondary one
/// otherwise. The label sets its own type, so the title stays regular weight.
struct RecordButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, primary: primary) }

    private struct Styled: View {
        let configuration: Configuration
        let primary: Bool
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false

        var body: some View {
            let active = hover || configuration.isPressed
            let fill: ColorRole = !enabled ? .band
                : primary ? (active ? .primaryHover : .primary) : (active ? .secondaryHover : .secondary)
            configuration.label
                .foregroundStyle(Color.ros(enabled ? (primary ? .onPrimary : .onSecondary) : .disabled))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.ros(fill), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onHover { hover = $0 }
        }
    }
}
