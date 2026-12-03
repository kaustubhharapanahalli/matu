import AppKit
import MatuCore
import SwiftUI

/// The Settings window. Every control writes through `AppModel.updateSettings`,
/// so nothing is saved until the user changes something.
struct SettingsView: View {
    let model: AppModel
    @ViewState private var addressText = ""
    @ViewState private var contextText = ""
    @ViewState private var editing: SummaryTemplate?
    @ViewState private var copiedMCP = false
    @AppStorage("nameOtherPerson") private var nameOtherPerson = true

    private static let languages = ["en_US", "en_GB", "en_IN", "en_SG", "en_AU", "en_CA"]

    var body: some View {
        Form {
            if let w = model.settingsLoadWarning {
                Section { Label { Text(w).rosText(.m, .badInk) } icon: { Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark)) } }
            }
            if let e = model.settingsSaveError {
                Section { MessageView(message: e, model: model) }
            }
            if let e = model.localStateError {
                Section { Label { Text(e).rosText(.m, .badInk) } icon: { Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark)) } }
            }
            appearanceSection
            modelSection
            templatesSection
            transcriptionSection
            calendarSection
            mcpSection
            peopleSection
            inboxSection
            storageSection
            permissionsSection
            Section { Button("How Matu works") { WindowRouter.shared.open("about") } }
        }
        .formStyle(.grouped)
        .font(Ros.font(.m))
        .scrollContentBackground(.hidden)
        .background(Color.ros(.page))
        .onAppear {
            addressText = model.settings.customBaseURL?.absoluteString ?? ""
            contextText = String(model.settings.contextTokens)
        }
        .sheet(item: $editing) { t in TemplateEditorSheet(model: model, template: t) }
    }

    private func issue(_ f: FieldIssue.Field) -> String? {
        model.settingsIssues.first { $0.field == f }?.message
    }

    // MARK: Model server

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: Binding(get: { model.settings.theme },
                                               set: { t in model.updateSettings { $0.theme = t } })) {
                Text("Light").tag(ThemeChoice.light)
                Text("Dark").tag(ThemeChoice.dark)
                Text("Match system").tag(ThemeChoice.system)
            }
        }
    }

    private var modelSection: some View {
        Section {
            Picker("Server", selection: Binding(get: { model.settings.serverPreset },
                                                set: { p in model.updateSettings { $0.serverPreset = p } })) {
                ForEach(ModelServerPreset.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if model.settings.serverPreset == .custom {
                TextField("Address", text: $addressText, prompt: Text("http://localhost:1234/v1"))
                    .onSubmit(applyAddress)
                if let p = SettingsValidation.addressProblem(addressText) { warn(p) }
            } else if let u = model.settings.serverPreset.defaultBaseURL {
                LabeledContent("Address", value: u.absoluteString)
            }
            HStack {
                Picker("Model", selection: Binding(get: { model.settings.model },
                                                   set: { m in model.updateSettings { $0.model = m } })) {
                    if !model.availableModels.contains(model.settings.model) {
                        Text(model.settings.model.isEmpty ? "Pick from the server's list" : "\(model.settings.model) (not on server)")
                            .tag(model.settings.model)
                    }
                    ForEach(model.availableModels, id: \.self) { Text($0).tag($0) }
                }
                Button(model.isProbing ? "Testing…" : "Test") { Task { await model.probeServer() } }
                    .disabled(model.isProbing)
            }
            if let m = model.modelAvailability.message { warn(m) }
            TextField("Context length (tokens)", text: $contextText)
                .onSubmit(applyContext)
            if let p = issue(.contextTokens) { warn(p) }
            Button("Find servers on this Mac") { Task { await model.detectServers() } }
            ForEach(model.detectedServers, id: \.baseURL) { s in
                HStack {
                    Text("\(s.preset.label) · \(s.models.count) models").font(Ros.font(.s))
                    Spacer()
                    Button("Use") { model.updateSettings { $0.serverPreset = s.preset } }.controlSize(.small)
                }
            }
        } header: {
            Text("Summaries · local model")
        } footer: {
            Text("The model list is read from the server's /v1/models. The meeting text is sent only to this address. Matu never picks a model for you.")
        }
    }

    private func applyAddress() {
        let t = addressText.trimmingCharacters(in: .whitespaces)
        guard SettingsValidation.addressProblem(t) == nil, let u = URL(string: t) else { return }
        model.updateSettings { $0.customBaseURL = u }
    }

    private func applyContext() {
        guard let n = Int(contextText.trimmingCharacters(in: .whitespaces)) else { return }
        model.updateSettings { $0.contextTokens = n }
    }

    // MARK: Templates

    private var templatesSection: some View {
        Section("Summary templates") {
            ForEach(model.catalog.all, id: \.id) { t in
                HStack {
                    Text(t.name)
                    if t.id == model.settings.defaultTemplateID { Text("· default").foregroundStyle(Color.ros(.muted)) }
                    if model.catalog.isEdited(t.id) { Text("· edited").foregroundStyle(Color.ros(.muted)) }
                    Spacer()
                    if t.id != model.settings.defaultTemplateID {
                        Button("Make default") { model.updateSettings { $0.defaultTemplateID = t.id } }.controlSize(.small)
                    }
                    Button("Edit prompt") { editing = t }.controlSize(.small)
                }
            }
            Button("New template…") {
                editing = SummaryTemplate(id: model.catalog.newID(for: "New template"), name: "New template",
                                          sections: ["Decisions", "Action items"])
            }
        }
    }

    // MARK: Transcription

    private var transcriptionSection: some View {
        Section("Transcription & recording") {
            Picker("Language", selection: Binding(get: { model.settings.localeIdentifier },
                                                  set: { l in
                                                      model.updateSettings { $0.localeIdentifier = l }
                                                      Task { await model.refreshSpeechStatus() }
                                                  })) {
                let ids = Self.languages.contains(model.settings.localeIdentifier)
                    ? Self.languages : [model.settings.localeIdentifier] + Self.languages
                ForEach(ids, id: \.self) { Text(ErrorMessages.languageName($0)).tag($0) }
            }
            HStack {
                let lang = ErrorMessages.languageName(model.settings.localeIdentifier)
                if let st = model.speechState {
                    let s = SpeechModelText.status(st, language: lang)
                    Text("Speech model: \(s.text)")
                    Spacer()
                    if s.offerDownload {
                        Button("Download speech model") { Task { await model.downloadSpeechModel() } }
                    }
                } else {
                    Text("Speech model: checking…")
                }
            }
            if let e = model.speechDownloadError { MessageView(message: e, model: model) }
            LabeledContent("Microphone", value: "System default")
            Toggle("Show the notepad when recording starts",
                   isOn: Binding(get: { model.settings.showNotepadWhenRecording },
                                 set: { v in model.updateSettings { $0.showNotepadWhenRecording = v } }))
            Toggle("Ask to record when a call starts",
                   isOn: Binding(get: { model.settings.askToRecordCalls },
                                 set: { v in model.updateSettings { $0.askToRecordCalls = v } }))
            LabeledContent("Start / stop shortcut", value: "⌘⇧R")
            LabeledContent("Mark shortcut", value: "⌘⇧M")
        }
    }

    // MARK: Calendar and consent

    private var calendarSection: some View {
        Section("Calendar, consent & other tools") {
            Toggle(isOn: Binding(get: { model.settings.useCalendar },
                                 set: { v in model.updateSettings { $0.useCalendar = v } })) {
                VStack(alignment: .leading) {
                    Text("Use my calendar")
                    Text("Reads macOS Calendar on this Mac to fill in the title, attendees and template. Nothing is uploaded.")
                        .rosText(.s, .muted)
                }
            }
            if model.settings.useCalendar {
                if model.calendarStatus == .notAsked {
                    Button("Allow calendar access") { Task { await model.requestCalendarAccess() } }
                }
                if let n = model.calendarNote { Text(n).rosText(.s, .muted) }
            }
            Toggle(isOn: $nameOtherPerson) {
                VStack(alignment: .leading) {
                    Text("Name the other person on one-to-one calls")
                    Text("“Others” becomes the attendee's name when the event has exactly one other person")
                        .rosText(.s, .muted)
                }
            }
            VStack(alignment: .leading) {
                Text("Consent message")
                TextEditor(text: Binding(get: { model.settings.consentMessage },
                                         set: { v in model.updateSettings { $0.consentMessage = v } }))
                    .frame(height: 60)
                Text("Copied by the recorder's “Copy consent message” link, to paste into the call chat")
                    .rosText(.s, .muted)
                if let p = issue(.consentMessage) { warn(p) }
            }
        }
    }

    // MARK: MCP

    /// People, and voice recognition. Internal, not private, so a
    /// render harness can show it without the permission rows.
    var peopleSection: some View {
        Section("People") {
            LabeledContent("\(model.personas.book.personas.count) people") {
                Button("Open People") { WindowRouter.shared.open("people") }
            }
            .help("The people you tag in transcripts. Their names and roles go into summaries.")
            Toggle("Recognise voices",
                   isOn: Binding(get: { model.settings.recogniseVoices && model.voiceModelsInstalled },
                                 set: { v in model.updateSettings { $0.recogniseVoices = v } }))
                .disabled(!model.voiceModelsInstalled)
                .help("Splits each recording into voices on this Mac and suggests who spoke from voices you have tagged before. Voices are learnt when you save tags in Who spoke.")
            if !model.voiceModelsInstalled {
                HStack {
                    Text("Voice models: not downloaded")
                    Spacer()
                    if model.voiceModelsDownloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Download voice models") { Task { await model.downloadVoiceModels() } }
                            .help("About 22 MB from Hugging Face (FluidInference/speaker-diarization-coreml, CC BY 4.0). Nothing is downloaded until you click.")
                    }
                }
            }
            if let e = model.voiceDownloadError { MessageView(message: e, model: model) }
        }
    }

    private var mcpSection: some View {
        Section {
            Text("Claude Code and other MCP clients can search and read meetings on this Mac. Read-only. Nothing runs until an AI tool starts it.")
                .rosText(.s, .muted)
            Text(MCPConfig.json(executablePath: model.mcpExecutablePath))
                .font(Ros.mono(.s)).textSelection(.enabled)
            HStack {
                Button(copiedMCP ? "Copied" : "Copy setup command") {
                    copy(MCPConfig.setupCommand(executablePath: model.mcpExecutablePath))
                    copiedMCP = true
                }
                Button("Copy JSON") { copy(MCPConfig.json(executablePath: model.mcpExecutablePath)) }
            }
        } header: {
            Text("AI tools (MCP)")
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        Section("Storage") {
            HStack {
                LabeledContent("Meetings folder", value: model.settings.meetingsFolder)
                Button("Change…") { chooseFolder() }
            }
            if let p = issue(.meetingsFolder) { warn(p) }
            let current = KeepAudioOption.from(days: model.settings.keepAudioDays)
            Picker("Keep audio", selection: Binding(get: { current }, set: { o in
                if let o { model.updateSettings { $0.keepAudioDays = o.days } }
            })) {
                if current == nil, let d = model.settings.keepAudioDays {
                    Text("\(d) days (set in settings.json)").tag(KeepAudioOption?.none)
                }
                ForEach(KeepAudioOption.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
            }
        }
    }

    // MARK: Inbox

    private var inboxSection: some View {
        Section {
            Toggle("Import recordings from the inbox folder",
                   isOn: Binding(get: { model.settings.watchInbox },
                                 set: { v in model.updateSettings { $0.watchInbox = v } }))
            HStack {
                LabeledContent("Inbox folder", value: InboxRules.displayPath(model.settings.inboxFolder))
                Button("Change…") { chooseInboxFolder() }
                Button("Show in Finder") { NSWorkspace.shared.open(model.settings.inboxFolderURL) }
                    .disabled(!FileManager.default.fileExists(atPath: model.settings.inboxFolderURL.path))
            }
            if let p = issue(.inboxFolder) { warn(p) }
            if model.settings.watchInbox, let p = model.inboxProblem { warn(p) }
        } header: {
            Text("Phone recordings")
        } footer: {
            Text("On your iPhone, share a recording and choose Save to Files → iCloud Drive → Matu Inbox. Matu imports it as an in-person meeting, then moves it to the Imported folder.")
        }
    }

    private func chooseInboxFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
        model.updateSettings { $0.inboxFolder = path }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
        model.updateSettings { $0.meetingsFolder = path }
        model.refreshLibrary()
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section("Permissions") {
            permission("Microphone", model.microphoneStatus, .openMicrophoneSettings, note: "Every recording")
            permission("Screen & System Audio Recording", model.screenAudioStatus, .openScreenRecordingSettings,
                       note: "Needed for online calls only")
            permission("Calendar", model.calendarStatus, .openCalendarSettings, note: "Optional")
            Text("macOS asks for each one the first time it is needed, never at launch.")
                .rosText(.s, .muted)
        }
    }

    private func permission(_ name: String, _ s: PermissionStatus, _ a: SuggestedAction, note: String) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name)
                Text(note).rosText(.s, .muted)
            }
            Spacer()
            Label {
                Text(s.rawValue).rosText(.m, s == .allowed ? .goodInk : .muted)
            } icon: {
                Image(systemName: s == .allowed ? "checkmark.circle" : "circle.dashed")
                    .foregroundStyle(Color.ros(s == .allowed ? .goodMark : .muted))
            }
            Button("Open System Settings") { model.open(a) }.controlSize(.small)
        }
    }

    private func warn(_ s: String) -> some View {
        Label { Text(s).rosText(.s, .badInk) } icon: {
            Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// Edits a template's name, sections and instructions; checked by
/// `TemplateCatalog.validated` before it is saved.
struct TemplateEditorSheet: View {
    let model: AppModel
    @ViewState var template: SummaryTemplate
    @ViewState private var sectionsText = ""
    @ViewState private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, template: SummaryTemplate) {
        self.model = model
        _template = ViewState(initialValue: template)
        _sectionsText = ViewState(initialValue: template.sections.joined(separator: "\n"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit template").font(Ros.font(.m, semibold: true))
            TextField("Name", text: $template.name)
            Text("Sections, one per line").font(Ros.font(.s))
            TextEditor(text: $sectionsText).frame(height: 120)
            Text("Extra instructions for the model").font(Ros.font(.s))
            TextEditor(text: $template.instructions).frame(height: 80)
            if let error { Text(error).rosText(.s, .badInk) }
            HStack {
                if model.catalog.isEdited(template.id) || !BuiltInTemplates.all.contains(where: { $0.id == template.id })
                    && model.catalog.template(template.id) != nil {
                    Button(BuiltInTemplates.all.contains { $0.id == template.id } ? "Restore built-in" : "Delete",
                           role: .destructive) {
                        model.revertTemplate(template.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    var t = template
                    t.sections = sectionsText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    while t.sections.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { t.sections.removeLast() }
                    do {
                        try model.saveTemplate(t)
                        dismiss()
                    } catch {
                        self.error = String(describing: error)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 460)
    }
}

/// "How Matu works": an overview of what Matu does with a meeting.
struct HowItWorksView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Matu").font(Ros.font(.xl, semibold: true))
            Text("Record any meeting, transcribe it on your Mac, and summarise it with a local model.")
            Text("Audio, transcripts and summaries stay on this machine. The only network call goes to a model server on localhost.")
                .foregroundStyle(Color.ros(.muted))
            Divider()
            step("01 · Capture", "Microphone, plus the call's audio for online calls, on separate tracks. Your notes are typed in the notepad; the calendar fills in the title.")
            step("02 · Transcribe", "Apple's on-device speech model runs after you stop, one track at a time, with a timestamp for every phrase.")
            step("03 · Label & merge", "The microphone track is labelled Me and the call track Others. Lines are interleaved by time.")
            step("04 · Summarise", "Any OpenAI-compatible server on this Mac: LM Studio, Ollama or mlx_lm.server. Your notes become headings it fills out.")
            step("05 · Library", "Read, search, tick off action items, play from any line, summarise again, and ask questions about one meeting.")
            Divider()
            Text("Tip: wear headphones on calls so your mic does not pick up the other side.").font(Ros.font(.s))
        }
        .padding(24)
        .frame(width: 520)
    }

    private func step(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Ros.font(.m, semibold: true))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
