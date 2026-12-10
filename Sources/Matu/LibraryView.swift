import AppKit
import MatuCore
import SwiftUI
import UniformTypeIdentifiers

/// The library window in the Paper layout: a sidebar of meetings, and each
/// meeting as a document page with its times hanging in the left margin.
struct LibraryView: View {
    @Bindable var model: AppModel
    @ViewState private var query = ""
    @ViewState private var filter: LibraryFilter = .all
    @ViewState private var report: SearchReport?
    @ViewState private var searchError: UserMessage?
    @ViewState private var jump: Double?
    @ViewState private var ask = AskInspectorState()

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 260, ideal: 290)
                .searchable(text: $query, placement: .sidebar, prompt: "Search meetings")
                .onChange(of: query) { runSearch() }
        } detail: {
            VStack(spacing: 0) {
                ForEach(model.banners) { b in BannerView(banner: b, model: model).padding(.horizontal) }
                if let id = model.selectedMeetingID, let m = model.listing.meetings.first(where: { $0.id == id }) {
                    MeetingDetailView(model: model, meeting: m, jump: $jump, ask: $ask).id(m.id)
                } else {
                    EmptyLibraryDetail(model: model, importFile: importFile)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color.ros(.page))
        }
        .tint(Color.ros(.accent))
        .onAppear { model.refreshLibrary() }
    }

    private var shownMeetings: [Meeting] {
        model.listing.meetings.filter { filter.includes($0, openActions: model.openActionCount($0)) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            FilterBar(selection: $filter)
                .padding(.horizontal, Ros.space(.s3)).padding(.top, Ros.space(.s2)).padding(.bottom, Ros.space(.s3))
            let empty = LibraryEmptyState.of(total: model.listing.meetings.count,
                                             shown: searching ? (report?.hits.count ?? 0) : shownMeetings.count,
                                             query: query, filter: filter)
            // The empty state is a row of the list rather than a view in its
            // place: a sidebar column without a list rendered blank in the
            // offscreen renders, and the list keeps the column's layout.
            List(selection: $model.selectedMeetingID) {
                if let empty, model.listError == nil {
                    emptyView(empty).listRowBackground(Color.clear)
                } else {
                    if let e = model.listError { MessageView(message: e, model: model) }
                    if searching { searchResults } else { meetingSections }
                    if !model.listing.problems.isEmpty {
                        Section {
                            ForEach(model.listing.problems, id: \.folderName) { p in
                                Label { Text(MeetingRowText.problem(p)).rosText(.s, .badInk) } icon: {
                                    Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
                                }
                            }
                        } header: { Text("Folders that could not be read").rosText(.s, .muted, semibold: true) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            if empty?.showsImport != true {
                Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
                Button(action: importFile) {
                    Label("Import audio or video file…", systemImage: "square.and.arrow.down")
                }
                // Muted, not accent: accent on the panel is below 4.5:1 (ThemeTests).
                .buttonStyle(QuietButtonStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s3))
            }
        }
        .background(Color.ros(.panel))
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private func emptyView(_ e: LibraryEmptyState) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text(e.title).rosText(.m, semibold: true)
            Text(e.detail).rosText(.s, .muted).lineLimit(5).fixedSize(horizontal: false, vertical: true)
            if e.showsImport {
                Button(action: importFile) { Label("Import a file…", systemImage: "square.and.arrow.down") }
                    .buttonStyle(SecondaryButtonStyle())
                    .padding(.top, Ros.space(.s1))
            }
        }
        .padding(.vertical, Ros.space(.s2))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var meetingSections: some View {
        let grouper = LibraryGrouper(clock: SystemClock(), timeZone: .current)
        ForEach(grouper.sections(shownMeetings), id: \.group) { section in
            Section {
                ForEach(section.meetings, id: \.id) { m in
                    MeetingRow(model: model, meeting: m, dayLabel: grouper.dayLabel(for: m.createdAt)).tag(m.id)
                }
            } header: { Text(section.group.title).rosText(.s, .muted, semibold: true) }
        }
    }

    @ViewBuilder private var searchResults: some View {
        if let e = searchError { MessageView(message: e, model: model) }
        if let r = report {
            ForEach(Array(r.hits.enumerated()), id: \.offset) { _, hit in
                Button {
                    model.selectedMeetingID = hit.meetingID
                    jump = hit.time
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hit.meetingTitle).rosText(.m, semibold: true)
                        Text(hit.snippet).rosText(.s, .muted).lineLimit(2)
                        if let t = hit.time { Text(TimeDisplay.elapsed(t)).rosText(.xs, .muted).monospacedDigit() }
                    }
                }
                .buttonStyle(.plain)
            }
            if !r.problems.isEmpty {
                Section {
                    ForEach(r.problems, id: \.folderName) { p in
                        Text(MeetingRowText.problem(p)).rosText(.s, .badInk)
                    }
                } header: { Text("Not searched").rosText(.s, .muted, semibold: true) }
            }
        }
    }

    private func runSearch() {
        do {
            report = try MeetingSearch(store: model.store).searchReport(query)
            searchError = nil
        } catch {
            report = nil
            searchError = ErrorMessages.message(for: error)
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.importFile(url) }
    }
}

/// A sidebar row: title, then the day, length, kind and open actions. A
/// failed or working meeting shows its state with an icon and a word.
struct MeetingRow: View {
    let model: AppModel
    let meeting: Meeting
    let dayLabel: String
    /// `.increased` while the list draws its selection highlight under the row.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let has = model.hasTranscript(meeting.id)
        let state = WorkState.of(meeting, hasTranscript: has)
        if prominence == .increased {
            // The list draws the selection in the system accent colour, which
            // no theme ink is checked against; the system's own primary and
            // secondary styles are, so the selected row uses them.
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title).font(Ros.font(.m)).foregroundStyle(.primary).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s1)) {
                    if state == .error || state == .offline {
                        Image(systemName: state == .offline ? "powerplug" : "xmark.circle").font(.system(size: 11))
                    }
                    Text(MeetingRowText.subtitle(meeting, dayLabel: dayLabel, hasTranscript: has,
                                                 openActions: model.openActionCount(meeting)))
                        .lineLimit(2)
                }
                .font(Ros.font(.s)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .contextMenu { menu }
        } else {
            plain(state, has: has)
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Who was here?…") { Task { await model.reaskWhoWasHere(meeting.id) } }
            .disabled(model.processingIDs.contains(meeting.id))
        Button("Show in Finder") { showInFinder(model, meeting.id) }
        Button("Move to Trash", role: .destructive) { model.moveToTrash(meeting.id) }
    }

    private func plain(_ state: WorkState, has: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(meeting.title).rosText(.m).lineLimit(1)
            switch state {
            case .error, .offline:
                Label {
                    Text(MeetingRowText.subtitle(meeting, dayLabel: dayLabel, hasTranscript: has,
                                                 openActions: model.openActionCount(meeting)))
                        .rosText(.s, .badInk).lineLimit(2)
                } icon: {
                    Image(systemName: state == .offline ? "powerplug" : "xmark.circle")
                        .font(.system(size: 11)).foregroundStyle(Color.ros(.badMark))
                }
            case .loading, .running:
                HStack(spacing: Ros.space(.s1)) {
                    Text(dayLabel).rosText(.s, .muted)
                    StatePill(state: state)
                }
            default:
                Text(MeetingRowText.subtitle(meeting, dayLabel: dayLabel, hasTranscript: has,
                                             openActions: model.openActionCount(meeting)))
                    .rosText(.s, .muted).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .contextMenu { menu }
    }
}

@MainActor func showInFinder(_ model: AppModel, _ id: String) {
    if let u = try? model.store.url(for: .meetingJSON, meetingID: id) {
        NSWorkspace.shared.activateFileViewerSelecting([u.deletingLastPathComponent()])
    }
}

/// The tabs of a meeting's detail page; the raw value is the tab's label.
enum DetailTab: String, CaseIterable { case summary = "Summary", transcript = "Transcript" }

/// The width of the left margin where times hang.
private let marginWidth: CGFloat = 64

/// One meeting as a page: title, metadata, quiet actions, then the summary or
/// the transcript. "Ask this meeting" opens beside it as an inspector.
struct MeetingDetailView: View {
    let model: AppModel
    let meeting: Meeting
    @Binding var jump: Double?
    @Binding var ask: AskInspectorState
    @ViewState private var tab: DetailTab = .summary
    @ViewState private var player = AudioPlayback()
    @ViewState private var followUp = false
    @ViewState private var renaming = false
    @ViewState private var newTitle = ""
    @ViewState private var tagging = false
    @ViewState private var fixToast: SpeakerFixToast?

    var body: some View {
        let summary = model.summaryWithPersonaNames(meeting.id)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if tab == .transcript, player.hasAudio || player.loadError != nil {
                    PlayerBar(meeting: meeting, player: player)
                    Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
                }
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: Ros.space(tab == .summary ? .s6 : .s5)) {
                            header(summary)
                            switch tab {
                            case .summary:
                                SummaryPageView(model: model, meeting: meeting, summary: summary, jumpTo: go)
                                if summary != nil { summariseAgain(summary: summary) }
                            case .transcript:
                                ScreenplayView(model: model, meeting: meeting, player: player,
                                               onFixed: { n, name in fixToast = SpeakerFixToast(count: n, name: name) })
                            }
                        }
                        .padding(.leading, marginWidth)
                        .frame(maxWidth: Theme.pageWidth + marginWidth, alignment: .leading)
                        .padding(.top, Ros.space(.s6)).padding(.bottom, Ros.space(.s7))
                        .padding(.trailing, Ros.space(.s6))
                        Spacer(minLength: 0)
                    }
                }
                .overlay(alignment: .bottom) { if let t = fixToast { toast(t) } }
            }
            .frame(maxWidth: .infinity)
            if ask.isOpen {
                Rectangle().fill(Color.ros(.line)).frame(width: Theme.Stroke.hairline)
                AskInspector(model: model, meeting: meeting, summary: summary, state: $ask, jumpTo: go)
                    .frame(width: 320)
            }
        }
        .background(Color.ros(.page))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("", selection: $tab) {
                    ForEach(DetailTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { withAnimation(Ros.animation(.medium, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { ask.toggle() } } label: {
                    Label { Text("Ask") } icon: { GlyphIcon(glyph: .ask) }
                        .labelStyle(.titleAndIcon)
                }
                .help(ask.isOpen ? "Close Ask this meeting" : "Ask this meeting")
            }
            ToolbarItem(placement: .primaryAction) { moreMenu(has: model.hasTranscript(meeting.id), summary: summary) }
        }
        .focusedSceneValue(\.meetingActions, meetingActions(has: model.hasTranscript(meeting.id), summary: summary))
        .onAppear {
            ask.show(meetingID: meeting.id)
            player.load(meetingID: meeting.id, store: model.store)
            if let t = jump { go(t); jump = nil }
        }
        .onChange(of: jump) { if let t = jump { go(t); jump = nil } }
        .onDisappear { player.stop() }
        .sheet(isPresented: $followUp) {
            if let summary { FollowUpSheet(model: model, meeting: meeting, summary: summary) }
        }
        .sheet(isPresented: $tagging) { SpeakerTaggingSheet(model: model, meeting: meeting) }
        .alert("Rename meeting", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Rename") { model.renameMeeting(meeting.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private func header(_ summary: Summary?) -> some View {
        let templateName = (summary?.templateID ?? meeting.templateID).flatMap { model.catalog.template($0)?.name }
        let has = model.hasTranscript(meeting.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s1)) {
                Text(meeting.title).rosText(.xl, semibold: true).textSelection(.enabled)
                Button { newTitle = meeting.title; renaming = true } label: { Image(systemName: "pencil") }
                    .buttonStyle(QuietButtonStyle())
                    .frame(width: 28, height: 28).contentShape(Rectangle())
                    .help("Rename this meeting").accessibilityLabel("Rename this meeting")
            }
            Text(MeetingHeaderText.pageLine(meeting, templateName: templateName, timeZone: .current))
                .rosText(.s, .muted).textSelection(.enabled)
                .padding(.top, Ros.space(.s1))
                .accessibilityLabel(MeetingHeaderText.line(meeting, templateName: templateName, timeZone: .current))
            if tab == .summary {
                if let notice = FailureNotice.of(meeting, hasTranscript: has) {
                    failure(notice).padding(.top, Ros.space(.s5))
                } else if meeting.status == .waitingToSummarize {
                    waiting.padding(.top, Ros.space(.s5))
                } else if case .loading = WorkState.of(meeting, hasTranscript: has) {
                    ProcessingStepsView(model: model, meeting: meeting, openTranscript: { tab = .transcript })
                        .padding(.top, Ros.space(.s5))
                }
                if has {
                    MeetingPeoplePanel(model: model, meeting: meeting, play: { player.play(from: $0) },
                                       openTranscript: { tab = .transcript })
                        .padding(.top, Ros.space(.s5))
                }
            }
        }
    }

    private func toast(_ t: SpeakerFixToast) -> some View {
        HStack(spacing: Ros.space(.s3)) {
            Text(t.count == 1 ? "1 line is now \(t.name)." : "\(t.count) lines are now \(t.name).").rosText(.m)
            Button("Summarise again") {
                fixToast = nil
                Task { await model.summarizeAgain(meeting.id, templateID: meeting.templateID) }
            }
            .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
            .disabled(model.processingIDs.contains(meeting.id))
            .help("Names already show in the summary. Summarise again only if what was said should be read differently.")
            Button { fixToast = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(QuietButtonStyle(size: .s))
                .frame(width: 28, height: 28).contentShape(Rectangle())
                .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s2))
        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        .padding(.bottom, Ros.space(.s5))
        .task(id: t) {
            try? await Task.sleep(for: .seconds(12))
            if fixToast == t { fixToast = nil }
        }
    }

    /// The page's actions, as the ⋯ toolbar menu. Their shortcuts are in the
    /// Meeting menu (MeetingCommands.swift).
    @ViewBuilder private func moreMenu(has: Bool, summary: Summary?) -> some View {
        let busy = model.processingIDs.contains(meeting.id)
        Menu {
            Button("Copy Markdown") { copyMarkdown() }.disabled(summary == nil)
            Button("Draft follow-up…") { followUp = true }.disabled(summary == nil)
            Button("Show in Finder") { showInFinder(model, meeting.id) }
            Divider()
            Button("Tag who spoke…") { tagging = true }.disabled(!has)
            Button("Who was here?…") { Task { await model.reaskWhoWasHere(meeting.id) } }.disabled(busy)
            Divider()
            Button("Move to Trash", role: .destructive) { model.moveToTrash(meeting.id) }.disabled(busy)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .help("More for this meeting")
    }

    private func meetingActions(has: Bool, summary: Summary?) -> MeetingActions {
        let busy = model.processingIDs.contains(meeting.id)
        return MeetingActions(copyMarkdown: summary == nil ? nil : { copyMarkdown() },
                              draftFollowUp: summary == nil ? nil : { followUp = true },
                              tagWhoSpoke: has ? { tagging = true } : nil,
                              whoWasHere: busy ? nil : { Task { await model.reaskWhoWasHere(meeting.id) } },
                              showInFinder: { showInFinder(model, meeting.id) })
    }

    /// "↻ Summarise again" at the foot of the summary: the templates, the
    /// current one ticked, and which model wrote this summary.
    @ViewBuilder private func summariseAgain(summary: Summary?) -> some View {
        let has = model.hasTranscript(meeting.id)
        let busy = model.processingIDs.contains(meeting.id)
        let current = summary?.templateID ?? meeting.templateID
        if has, !busy {
            Menu {
                ForEach(model.catalog.all, id: \.id) { t in
                    Button { Task { await model.summarizeAgain(meeting.id, templateID: t.id) } } label: {
                        if t.id == current { Label(t.name, systemImage: "checkmark") } else { Text(t.name) }
                    }
                }
                if let m = meeting.summaryModel, !m.isEmpty {
                    Divider()
                    Button("Summarised with \(m)") {}.disabled(true)
                }
            } label: {
                Label { Text("Summarise again") } icon: { GlyphIcon(glyph: .summarizeAgain) }
            }
            .menuStyle(.button).menuIndicator(.visible).fixedSize()
            .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
            .help("Write the summary again, with this or another template")
        }
    }

    private func failure(_ n: FailureNotice) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            HStack(spacing: Ros.space(.s2)) {
                StatePill(state: n.state)
                Text(n.title).rosText(.m, .badInk, semibold: true)
            }
            Text(n.detail).rosText(.m).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(n.saved).rosText(.s, .muted)
            HStack(spacing: Ros.space(.s2)) {
                ForEach(n.actions, id: \.self) { a in
                    switch a {
                    case .summarizeAgain:
                        Button(a.title) { Task { await model.summarizeAgain(meeting.id, templateID: nil) } }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(model.processingIDs.contains(meeting.id))
                    case .processAgain:
                        Button(a.title) { Task { await model.process(meeting.id) } }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(model.processingIDs.contains(meeting.id))
                    case .openSettings:
                        Button(a.title) { model.open(.openSettings) }.buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
        .padding(Ros.space(.s3))
        .overlay(alignment: .leading) { Rectangle().fill(Color.ros(.badMark)).frame(width: 2) }
    }

    /// A transcribed meeting whose summary waits for the schedule in Settings.
    private var waiting: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text(model.waitReasons[meeting.id] ?? "Checking when to summarise…")
                .rosText(.m, semibold: true).fixedSize(horizontal: false, vertical: true)
            Text("The transcript is saved.").rosText(.s, .muted)
            HStack(spacing: Ros.space(.s2)) {
                Button("Summarise now") { Task { await model.summarizeAgain(meeting.id, templateID: nil) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.processingIDs.contains(meeting.id))
                Button("Open Settings") { model.open(.openSettings) }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(Ros.space(.s3))
        .overlay(alignment: .leading) { Rectangle().fill(Color.ros(.line)).frame(width: 2) }
    }

    /// A clicked time opens the transcript there and plays from it.
    private func go(_ t: Double) {
        tab = .transcript
        player.play(from: t)
    }

    private func copyMarkdown() {
        guard let s = model.summaryWithPersonaNames(meeting.id) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(SummaryRenderer.markdown(s, title: meeting.title), forType: .string)
    }
}

/// A page row: an optional time hanging in the left margin, then the content.
struct MarginRow<Content: View>: View {
    let time: Double?
    let jumpTo: (Double) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            MarginTime(time: time, action: jumpTo)
                .frame(width: marginWidth - Ros.space(.s3), alignment: .trailing)
                .padding(.trailing, Ros.space(.s3))
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, -marginWidth)
    }
}

/// The summary as a page, in `SummaryPage`'s order: Overview, People, action
/// items, your notes filled out, the topics, then the template's other sections.
struct SummaryPageView: View {
    let model: AppModel
    let meeting: Meeting
    let summary: Summary?
    let jumpTo: (Double) -> Void
    @ViewState private var rawNotes = false

    var body: some View {
        if let s = summary {
            let done = model.localState.doneActions[meeting.id] ?? []
            let items = ActionItems.items(in: s)
            VStack(alignment: .leading, spacing: Ros.space(.s6)) {
                let page = SummaryPage.sections(s, done: done)
                ForEach(Array(page.enumerated()), id: \.offset) { i, sec in
                    switch sec.kind {
                    case .people:
                        block(sec.label) {
                            VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                                ForEach(Array(sec.lines.enumerated()), id: \.offset) { _, l in
                                    personLine(l)
                                }
                            }
                        }
                    case .topic:
                        // One "Topics" label over the run of topics, then each
                        // topic as a titled paragraph with its points.
                        VStack(alignment: .leading, spacing: Ros.space(.s4)) {
                            if i == 0 || page[i - 1].kind != .topic { SectionLabel(text: "Topics") }
                            topicBlock(sec)
                        }
                    case .overview:
                        // The design opens the page with the overview as a lead
                        // paragraph, unlabelled; the label stays for VoiceOver.
                        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                            ForEach(Array(sec.lines.enumerated()), id: \.offset) { _, l in
                                reading(l.text, .l)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(sec.label)
                        .accessibilityAddTraits(.isHeader)
                    case .notes:
                        block(sec.label) {
                            ForEach(Array(sec.lines.enumerated()), id: \.offset) { _, l in
                                MarginRow(time: l.time, jumpTo: jumpTo) {
                                    VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                                        HStack(spacing: Ros.space(.s2)) {
                                            if l.isMark { GlyphIcon(glyph: .mark, size: 14).foregroundStyle(Color.ros(.muted)) }
                                            Text(l.title ?? "").rosText(.m, semibold: true)
                                        }
                                        if !rawNotes { reading(l.text, .m) }
                                    }
                                }
                            }
                            Toggle("Show my raw notes", isOn: $rawNotes).toggleStyle(.checkbox).rosText(.s, .muted)
                                .help("Hide the model's text and show only what you typed")
                        }
                    case .section:
                        block(sec.label) {
                            ForEach(Array(sec.lines.enumerated()), id: \.offset) { _, l in
                                MarginRow(time: l.time, jumpTo: jumpTo) { reading(l.text, .m) }
                            }
                        }
                    case .actions:
                        block(sec.label) {
                            ForEach(Array(sec.lines.enumerated()), id: \.offset) { _, l in
                                if let item = items.first(where: { $0.key == l.actionKey }) {
                                    MarginRow(time: l.time, jumpTo: jumpTo) { actionLine(item, l) }
                                }
                            }
                            if !items.isEmpty {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(ActionItems.checklist(items, done: done), forType: .string)
                                } label: { Label("Copy as checklist", systemImage: "doc.on.doc") }
                                    .buttonStyle(QuietButtonStyle(ink: .accent))
                            }
                        }
                    }
                }
            }
        } else if meeting.status != .transcribing, meeting.status != .summarizing {
            // While Matu works, the steps above say so; "No summary yet" would repeat it.
            Text(meeting.status == .ready ? "No summary file was found for this meeting." : "No summary yet.")
                .rosText(.m, .muted)
        }
    }

    private func personLine(_ l: PageLine) -> some View {
        let name = l.title ?? ""
        return Group {
            if l.text.isEmpty {
                Text(name).rosText(.m, semibold: true)
            } else {
                Text("\(Text(name).bold())  \(Text(l.text).foregroundStyle(Color.ros(.muted)))").rosText(.m)
            }
        }
        .textSelection(.enabled)
    }

    private func topicBlock(_ sec: PageSection) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            MarginRow(time: sec.time, jumpTo: jumpTo) {
                Text(sec.label).rosText(.l, semibold: true).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if !sec.intro.isEmpty { reading(sec.intro, .m) }
            ForEach(Array(sec.lines.enumerated()), id: \.offset) { _, l in
                MarginRow(time: l.time, jumpTo: jumpTo) {
                    HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s2)) {
                        Text("•").rosText(.m, .muted)
                        pointText(l)
                    }
                }
            }
        }
    }

    private func pointText(_ l: PageLine) -> some View {
        let body = l.title.map { Text("\(Text($0).bold()): \(l.text)") } ?? Text(l.text)
        return body.rosText(.m)
            .lineSpacing(Theme.TypeSize.m.points * (Theme.readingLineHeight - 1.2))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func actionLine(_ item: ActionItem, _ l: PageLine) -> some View {
        let isDone = model.isDone(item, meetingID: meeting.id)
        return HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s2)) {
            Toggle(isOn: Binding(get: { isDone }, set: { _ in model.toggleDone(item, meetingID: meeting.id) })) {
                EmptyView()
            }
            .toggleStyle(.checkbox).labelsHidden()
            .accessibilityLabel(item.text)
            VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                Text(l.text).rosText(.m, isDone ? .muted : .text).strikethrough(isDone)
                    .textSelection(.enabled)
                if let o = l.owner { ownerChip(o) }
            }
        }
    }

    /// The owner as a chip: solid if they were ticked as present, dashed
    /// and marked "?" if the summary named them on its own.
    private func ownerChip(_ owner: String) -> some View {
        let present = Roster.people(of: meeting, in: model.personas.book).map(\.name)
        let sure = ActionItemOwner.isConfirmed(owner, present: present)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small)
        return Text(sure ? owner : "\(owner)?").rosText(.s, sure ? .text : .muted)
            .padding(.horizontal, Ros.space(.s2)).padding(.vertical, 1)
            .background(sure ? Color.ros(.raised) : .clear, in: shape)
            .overlay(shape.stroke(Color.ros(.line),
                                  style: StrokeStyle(lineWidth: Theme.Stroke.hairline, dash: sure ? [] : [3, 2])))
            .help(sure ? "Owner: \(owner)" : "The summary named \(owner), who is not ticked in Who was here?")
            .accessibilityLabel(sure ? "Owner \(owner)" : "Owner \(owner), not confirmed")
    }

    private func reading(_ text: String, _ size: Theme.TypeSize) -> some View {
        Text(text).rosText(size)
            .lineSpacing(size.points * (Theme.readingLineHeight - 1.2))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func block<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s4)) {
            SectionLabel(text: label)
            content()
        }
    }
}

/// The player above the transcript: play, position, track and speed.
struct PlayerBar: View {
    let meeting: Meeting
    let player: AudioPlayback
    @ViewState private var scrubbing: Double?

    var body: some View {
        HStack(spacing: Ros.space(.s3)) {
            if player.hasAudio {
                Button { player.isPlaying ? player.pause() : player.play() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .foregroundStyle(Color.ros(.onPrimary))
                        .frame(width: Ros.space(.s6), height: Ros.space(.s6))
                        .background(Color.ros(.primary), in: Circle())
                }
                .buttonStyle(.plain)
                .help(player.isPlaying ? "Pause" : "Play")
                Text(TranscriptPresentation.playerLabel(position: scrubbing ?? player.position, duration: player.duration))
                    .font(Ros.font(.s).monospacedDigit()).foregroundStyle(Color.ros(.muted))
                    .fixedSize()
                Slider(value: Binding(get: { scrubbing ?? player.position },
                                      set: { scrubbing = $0 }),
                       in: 0...max(player.duration, 1)) { editing in
                    if !editing, let t = scrubbing {
                        if player.isPlaying { player.play(from: t) } else { player.seek(t) }
                        scrubbing = nil
                    }
                }
                .controlSize(.small)
                .tint(Color.ros(.accent))
                .accessibilityLabel("Position")
                if meeting.mode == .call {
                    Picker("", selection: Binding(get: { player.track }, set: { player.track = $0 })) {
                        ForEach(PlaybackTrack.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .padding(.leading, Ros.space(.s3))
                    .help("Which side of the call to hear")
                }
                Button(TranscriptPresentation.speedLabel(player.speed)) {
                    player.speed = TranscriptPresentation.nextSpeed(after: player.speed)
                }
                .buttonStyle(SpeedButtonStyle())
                .help("Playback speed")
            } else if let e = player.loadError {
                Text(e).rosText(.s, .muted)
                Spacer()
            }
        }
        .padding(.horizontal, Ros.space(.s5)).padding(.vertical, Ros.space(.s2))
        .background(Color.ros(.page))
    }
}

/// The speed control: its own small box, so it never reads as part of the
/// track picker beside it.
struct SpeedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Ros.font(.s, semibold: true).monospacedDigit())
            .foregroundStyle(Color.ros(.text))
            .frame(minWidth: Ros.space(.s6))
            .padding(.horizontal, Ros.space(.s2)).padding(.vertical, Ros.space(.s1))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small)
                .stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The transcript as a screenplay: the speaker's name in small capitals above
/// their lines, times in the margin, and each Mark as a ruled line.
struct ScreenplayView: View {
    let model: AppModel
    let meeting: Meeting
    let player: AudioPlayback
    /// Called after an inline fix: how many lines, and the new name.
    var onFixed: (Int, String) -> Void = { _, _ in }
    @ViewState private var find = ""
    /// The labelled line whose "Who said this?" popover is open.
    @ViewState private var fixing: Int?
    @ViewState private var alsoSameVoice = false
    @ViewState private var newPerson = ""
    @AppStorage("nameOtherPerson") private var nameOtherPerson = true
    @ViewState private var renameSpeaker: Speaker?
    @ViewState private var newName = ""

    var body: some View {
        let segments = (try? model.store.loadTranscript(id: meeting.id) ?? nil) ?? []
        let notes = (try? model.store.loadNotes(id: meeting.id) ?? nil) ?? []
        let names = TranscriptPresentation.speakerNames(meeting, renames: model.localState.renames(for: meeting.id),
                                                        nameOtherPerson: nameOtherPerson)
        let rows = TranscriptPresentation.rows(segments: segments, notes: notes,
                                               lineNames: model.lineNames(meeting, segments: segments, base: names),
                                               query: find)
        let lines = Screenplay.lines(rows, filtered: !find.trimmingCharacters(in: .whitespaces).isEmpty)
        let shownNames = model.lineNames(meeting, segments: segments, base: names)
        let guessed = model.guessedLines(meeting, segments: segments)
        // No line is "being played" when there is no audio to play.
        let playing = player.hasAudio ? TranscriptPresentation.segmentIndex(at: player.position, in: segments) : nil
        VStack(alignment: .leading, spacing: Ros.space(.s5)) {
            HStack(spacing: Ros.space(.s2)) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.ros(.muted))
                TextField("Find in transcript", text: $find).textFieldStyle(.plain).font(Ros.font(.m))
            }
            .padding(.horizontal, Ros.space(.s3)).padding(.vertical, Ros.space(.s2))
            .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small).stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
            .frame(maxWidth: 280)
            if segments.isEmpty {
                Text("No transcript yet.").rosText(.m, .muted)
            } else {
                ScrollViewReader { proxy in
                    LazyVStack(alignment: .leading, spacing: Ros.space(.s1)) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            lineView(line, segments: segments, playing: playing,
                                     context: FixContext(lines: lines, names: shownNames, guessed: guessed)).id(i)
                        }
                    }
                    .onChange(of: playing) {
                        if let p = playing, let i = lines.firstIndex(where: {
                            if case .speech(let idx, _, _, _, _) = $0 { return idx == p } else { return false }
                        }) {
                            withAnimation(Ros.animation(.medium, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                                proxy.scrollTo(i, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .alert("Rename speaker", isPresented: Binding(get: { renameSpeaker != nil }, set: { if !$0 { renameSpeaker = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let s = renameSpeaker { model.rename(s, to: newName, meetingID: meeting.id) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// What a speaker label needs to offer a fix.
    struct FixContext {
        let lines: [ScreenplayLine]
        let names: [String]
        let guessed: Set<Int>
    }

    @ViewBuilder private func lineView(_ line: ScreenplayLine, segments: [TranscriptSegment], playing: Int?,
                                       context: FixContext) -> some View {
        switch line {
        case .marker(let t, let label):
            MarginRow(time: t, jumpTo: { player.play(from: $0) }) {
                VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                    Rectangle().fill(Color.ros(.contextMark)).frame(height: Theme.Stroke.hairline)
                    HStack(spacing: Ros.space(.s1)) {
                        GlyphIcon(glyph: .mark, size: 14)
                        Text(label.uppercased()).font(Ros.font(.xs, semibold: true))
                            .tracking(Theme.tracking * Theme.TypeSize.xs.points)
                    }
                    .foregroundStyle(Color.ros(.muted))
                }
            }
            .padding(.vertical, Ros.space(.s2))
        case .speech(let idx, let t, let speaker, let text, let isMe):
            MarginRow(time: speaker == nil ? nil : t, jumpTo: { player.play(from: $0) }) {
                VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                    if let speaker {
                        speakerLabel(speaker, index: idx, isMe: isMe, segments: segments, context: context)
                    }
                    Text(text).rosText(.m)
                        .lineSpacing(Theme.TypeSize.m.points * (Theme.readingLineHeight - 1.2))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .onTapGesture(count: 2) { player.play(from: t) }
                        .accessibilityHint("Double-click to play from here")
                        .accessibilityAction(named: "Play from here") { player.play(from: t) }
                }
                .padding(.vertical, Ros.space(.s1)).padding(.horizontal, Ros.space(.s2))
                .background(idx == playing ? Color.ros(.highlight) : Color.clear,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .padding(.leading, -Ros.space(.s2))
            }
            .padding(.top, speaker == nil ? 0 : Ros.space(.s3))
        }
    }

    /// The speaker name above a run of lines. Clicking it asks "Who said
    /// this?" for the run; a guessed name is underlined with dots.
    private func speakerLabel(_ speaker: String, index idx: Int, isMe: Bool, segments: [TranscriptSegment],
                              context: FixContext) -> some View {
        let isGuess = context.guessed.contains(idx)
        return Button {
            alsoSameVoice = false
            newPerson = ""
            fixing = idx
        } label: {
            Text(speaker.uppercased())
                .font(Ros.font(.xs, semibold: true))
                .tracking(Theme.tracking * Theme.TypeSize.xs.points)
                .foregroundStyle(Color.ros(isMe ? .focusInk : .muted))
                .overlay(alignment: .bottom) {
                    if isGuess {
                        Line().stroke(Color.ros(.muted), style: StrokeStyle(lineWidth: 1, dash: [1, 2]))
                            .frame(height: 1).offset(y: 2)
                    }
                }
                .frame(minHeight: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isGuess ? "Matu's guess from an earlier voice sample. Click to fix who said this."
                      : "Click to fix who said this. Right-click to rename the speaker in this meeting.")
        .accessibilityLabel(isGuess ? "\(speaker), guessed" : speaker)
        .accessibilityHint("Choose who said these lines")
        .contextMenu {
            if idx < segments.count {
                Button("Rename speaker…") { newName = speaker; renameSpeaker = segments[idx].speaker }
            }
        }
        .popover(isPresented: Binding(get: { fixing == idx }, set: { if !$0 { fixing = nil } }), arrowEdge: .bottom) {
            fixPopover(idx, segments: segments, context: context)
        }
    }

    private func fixPopover(_ idx: Int, segments: [TranscriptSegment], context: FixContext) -> some View {
        let run = SpeakerFix.run(startingAt: idx, in: context.lines)
        let lv = LineVoices(transcript: segments, voices: model.meetingVoices(meeting.id))
        let same = SpeakerFix.sameVoice(as: idx, transcript: segments, voices: lv, names: context.names)
        let extra = same.filter { !run.contains($0) }
        let voiceName = lv.voice(ofLine: idx).flatMap { lv.label(of: $0) }
            ?? (context.names.indices.contains(idx) ? context.names[idx] : "this voice")
        let choices = SpeakerFix.choices(present: Roster.people(of: meeting, in: model.personas.book).map(\.id),
                                         book: model.personas.book)
        let first = run.first.flatMap { segments.indices.contains($0) ? segments[$0].start : nil } ?? 0
        let last = run.last.flatMap { segments.indices.contains($0) ? segments[$0].start : nil } ?? first
        let apply: (Persona) -> Void = { p in
            let lines = alsoSameVoice ? Array(Set(run + extra)).sorted() : run
            if model.tagLines(lines, as: p.id, meetingID: meeting.id) { onFixed(lines.count, p.name) }
            fixing = nil
        }
        return VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text("Who said this?").rosText(.m, semibold: true)
            Text(run.count == 1 ? "1 line at \(TimeFormat.clock(first))"
                 : "\(run.count) lines from \(TimeFormat.clock(first)) to \(TimeFormat.clock(last))")
                .rosText(.s, .muted)
            if !choices.present.isEmpty {
                Text("In this meeting").rosText(.xs, .muted, semibold: true).padding(.top, Ros.space(.s1))
                ForEach(Array(choices.present.prefix(9).enumerated()), id: \.element.id) { n, p in
                    Button { apply(p) } label: {
                        HStack {
                            Text(p.name).rosText(.m)
                            Spacer()
                            Text("\(n + 1)").rosText(.xs, .muted).monospacedDigit()
                        }
                        .frame(minHeight: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character("\(n + 1)")), modifiers: [])
                }
            }
            if !choices.others.isEmpty {
                Menu("Others in People") {
                    ForEach(choices.others, id: \.id) { p in Button(p.name) { apply(p) } }
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            HStack(spacing: Ros.space(.s1)) {
                TextField("New person…", text: $newPerson).textFieldStyle(.roundedBorder)
                    .onSubmit { addAndApply(apply) }
                Button("Add") { addAndApply(apply) }
                    .disabled(newPerson.allSatisfy(\.isWhitespace))
            }
            if !extra.isEmpty {
                Toggle("Also the \(extra.count) other \(extra.count == 1 ? "line" : "lines") in \(voiceName)", isOn: $alsoSameVoice)
                    .toggleStyle(.checkbox).rosText(.s)
                    .padding(.top, Ros.space(.s1))
            }
        }
        .padding(Ros.space(.s4))
        .frame(width: 280)
    }

    private func addAndApply(_ apply: (Persona) -> Void) {
        let name = newPerson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let id = model.personas.book.persona(named: name)?.id ?? model.addPersona(name: name)
        if let id, let p = model.personas.book.persona(id) { apply(p) }
    }
}

/// "Ask this meeting": a right-hand inspector that answers from the transcript.
struct AskInspector: View {
    let model: AppModel
    let meeting: Meeting
    let summary: Summary?
    @Binding var state: AskInspectorState
    let jumpTo: (Double) -> Void
    @ViewState private var turns: [(q: String, a: AskAnswer?, error: UserMessage?)] = []
    @ViewState private var asking = false

    var body: some View {
        let has = model.hasTranscript(meeting.id)
        let unavailable = AskInspectorState.unavailableReason(hasTranscript: has, busy: asking)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Ros.space(.s2)) {
                GlyphIcon(glyph: .ask, size: Theme.Icon.button).foregroundStyle(Color.ros(.muted))
                Text("Ask this meeting").rosText(.m, semibold: true)
                Spacer()
                Button { state.toggle() } label: { Image(systemName: "xmark") }
                    .buttonStyle(QuietButtonStyle()).help("Close")
            }
            .padding(Ros.space(.s4))
            Text(model.settings.model).rosText(.xs, .muted).padding(.horizontal, Ros.space(.s4))
            ScrollView {
                VStack(alignment: .leading, spacing: Ros.space(.s4)) {
                    ForEach(Array(turns.enumerated()), id: \.offset) { _, t in
                        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                            Text(t.q).rosText(.m, semibold: true)
                            if let a = t.a {
                                Text(a.text).rosText(.m)
                                    .lineSpacing(Theme.TypeSize.m.points * (Theme.readingLineHeight - 1.2))
                                    .textSelection(.enabled)
                                if !a.citedTimes.isEmpty {
                                    HStack(spacing: Ros.space(.s2)) {
                                        Text("From").rosText(.xs, .muted)
                                        ForEach(a.citedTimes, id: \.self) { MarginTime(time: $0, action: jumpTo) }
                                    }
                                }
                            }
                            if asking && t.a == nil && t.error == nil { StatePill(state: .loading("Answering…")) }
                            if let e = t.error { MessageView(message: e, model: model, meetingID: meeting.id) }
                        }
                    }
                }
                .padding(Ros.space(.s4))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
            VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                Text(AskInspectorState.caption).rosText(.xs, .dim).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Ros.space(.s2)) {
                    ForEach(AskInspectorState.suggestions, id: \.self) { s in
                        Button(s) { state.draft = s; send(has: has) }
                            .buttonStyle(QuietButtonStyle())
                            .padding(.horizontal, Ros.space(.s2))
                            .overlay(Capsule().stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
                            .disabled(unavailable != nil)
                    }
                }
                HStack(spacing: Ros.space(.s2)) {
                    TextField("Ask a question about this meeting", text: $state.draft)
                        .textFieldStyle(.plain).font(Ros.font(.m))
                        .onSubmit { send(has: has) }
                    Button { send(has: has) } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(unavailable != nil || state.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help(unavailable ?? "Ask")
                }
                .padding(Ros.space(.s2))
                .background(Color.ros(.page), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small).stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
                if let unavailable, !asking { Text(unavailable).rosText(.xs, .muted) }
            }
            .padding(Ros.space(.s4))
        }
        .background(Color.ros(.raised))
    }

    private func send(has: Bool) {
        guard let text = state.submit(hasTranscript: has, busy: asking) else { return }
        guard let chat = model.chatClient else {
            turns.append((text, nil, ErrorMessages.noServerAddress))
            return
        }
        asking = true
        let history = turns.flatMap { t -> [ChatMessage] in
            guard let a = t.a else { return [] }
            return [ChatMessage(role: .user, content: t.q), ChatMessage(role: .assistant, content: a.text)]
        }
        turns.append((text, nil, nil))
        let slot = turns.count - 1
        let store = model.store
        let id = meeting.id
        let duration = meeting.duration
        let summary = summary
        let modelID = model.settings.model
        let wanted = model.settings.contextTokens
        let preparer = model.modelContextPreparer()
        Task {
            defer { asking = false }
            do {
                let context = try await preparer?.prepare(model: modelID, contextTokens: wanted) ?? wanted
                do {
                    let asker = MeetingAsker(chat: chat, model: modelID, contextTokens: context)
                    let transcript = try store.loadTranscript(id: id) ?? []
                    let notes = try store.loadNotes(id: id) ?? []
                    let a = try await asker.ask(text, transcript: transcript, notes: notes, summary: summary,
                                                duration: duration, history: history)
                    if slot < turns.count { turns[slot].a = a }
                } catch {
                    await preparer?.release(model: modelID, after: AppModel.idleBeforeUnload)
                    throw error
                }
                await preparer?.release(model: modelID, after: AppModel.idleBeforeUnload)
            } catch {
                if slot < turns.count { turns[slot].error = ErrorMessages.message(for: error) }
            }
        }
    }
}

/// "Draft follow-up": asks the model for an email from the summary.
struct FollowUpSheet: View {
    let model: AppModel
    let meeting: Meeting
    let summary: Summary
    @Environment(\.dismiss) private var dismiss
    @ViewState private var draft = ""
    @ViewState private var error: UserMessage?
    @ViewState private var working = true

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s3)) {
            HStack(spacing: Ros.space(.s2)) {
                GlyphIcon(glyph: .draftFollowUp, size: Theme.Icon.button)
                Text("Follow-up email").rosText(.l, semibold: true)
            }
            if working { StatePill(state: .loading("Drafting with \(model.settings.model)…")) }
            if let error { MessageView(message: error, model: model, meetingID: meeting.id) }
            TextEditor(text: $draft).font(Ros.font(.m)).frame(minHeight: 260)
                .scrollContentBackground(.hidden)
                .padding(Ros.space(.s2))
                .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            HStack {
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(draft, forType: .string)
                } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(draft.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(Ros.space(.s5))
        .frame(width: 560)
        .background(Color.ros(.page))
        .task { await draftIt() }
    }

    private func draftIt() async {
        defer { working = false }
        guard let chat = model.chatClient else { return }
        let messages = FollowUpDrafter.messages(summary: summary, title: meeting.title, attendees: meeting.attendees ?? [])
        let modelID = model.settings.model
        let preparer = model.modelContextPreparer()
        do {
            // Load through the preparer, so the model gets Matu's context and
            // is unloaded again once idle, rather than loaded by the server on
            // first use and left in memory.
            _ = try await preparer?.prepare(model: modelID, contextTokens: model.settings.contextTokens)
            do {
                draft = try await chat.complete(ChatRequest(model: modelID, messages: messages, temperature: 0))
            } catch {
                await preparer?.release(model: modelID, after: AppModel.idleBeforeUnload)
                throw error
            }
            await preparer?.release(model: modelID, after: AppModel.idleBeforeUnload)
        } catch {
            self.error = ErrorMessages.message(for: error)
        }
    }
}

/// The sidebar's filter, as in the design: a band-coloured track with the
/// chosen segment raised. Each segment sizes to its word, so "Open actions"
/// is never squeezed the way the system segmented control squeezes it.
struct FilterBar: View {
    @Binding var selection: LibraryFilter

    var body: some View {
        HStack(spacing: 0) {
            ForEach(LibraryFilter.allCases, id: \.self) { f in
                Button { selection = f } label: {
                    Text(f.label)
                        .font(Ros.font(.s, semibold: f == selection))
                        .foregroundStyle(Color.ros(f == selection ? .text : .muted))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, Ros.space(.s2)).padding(.vertical, Ros.space(.s1))
                        .frame(maxWidth: .infinity)
                        .background(f == selection ? Color.ros(.raised) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(f == selection ? .isSelected : [])
            }
        }
        .padding(Ros.space(.s1) / 2)
        .background(Color.ros(.band), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }
}

/// A horizontal line across its frame, for the dotted underline of a
/// guessed speaker name.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// The note after an inline speaker fix, with the way to summarise again.
struct SpeakerFixToast: Equatable {
    let count: Int
    let name: String
}

/// The library with no meeting open: what to do next, not just "nothing
/// selected". The record buttons are the menu bar's, so the filled one and
/// its shortcut follow the same call-app detection.
struct EmptyLibraryDetail: View {
    let model: AppModel
    let importFile: () -> Void

    var body: some View {
        let buttons = RecordChoice.buttons(runningCallApps: model.runningCallApps.map(\.name))
        VStack(spacing: Ros.space(.s4)) {
            VStack(spacing: Ros.space(.s1)) {
                Text(model.listing.meetings.isEmpty ? "Record your first meeting" : "Pick a meeting, or record one")
                    .rosText(.l, semibold: true)
                Text("Recordings stay on this Mac.").rosText(.m, .muted)
            }
            VStack(spacing: Ros.space(.s2)) {
                ForEach(buttons, id: \.mode) { b in
                    let label = HStack(spacing: Ros.space(.s2)) {
                        GlyphIcon(glyph: b.mode == .call ? .recordCall : .recordInPerson, size: Theme.Icon.button)
                        Text(b.title)
                        Spacer()
                        if let k = b.shortcut { Text(k).font(Ros.font(.s)) }
                    }
                    .frame(width: 240)
                    let action: () -> Void = {
                        Task { await model.startRecording(mode: b.mode, callApp: nil, templateID: nil) }
                    }
                    Group {
                        if b.isDetected {
                            Button(action: action) { label }.buttonStyle(PrimaryButtonStyle())
                        } else {
                            Button(action: action) { label }.buttonStyle(OutlineButtonStyle())
                        }
                    }
                    .disabled(model.recorder.phase != .idle)
                    .help(b.detail)
                }
            }
            Button("Import a file…", action: importFile)
                .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
        }
        .padding(Ros.space(.s6))
    }
}
