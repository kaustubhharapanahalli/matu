import MatuCore
import SwiftUI

/// People: list, add, rename, role, notes, merge and delete personas.
/// Shown in its own window, `Window("People", id: "people")`.
struct PersonasView: View {
    let model: AppModel

    @ViewState private var selection: String?
    @ViewState private var name = ""
    @ViewState private var role = ""
    @ViewState private var notes = ""
    @ViewState private var adding = false
    @ViewState private var newName = ""
    @ViewState private var pendingDelete: (id: String, name: String, refs: PersonaReferences)?
    @ViewState private var pendingMerge: (source: Persona, target: Persona)?
    @ViewState private var player = AudioPlayback()
    @ViewState private var clip: VoiceClip?
    @ViewState private var editing = false
    /// Clips of each listed sample, by ``sampleKey(_:_:)``.
    @ViewState private var sampleClips: [String: VoiceClip] = [:]
    @ViewState private var showAllSamples = false
    @ViewState private var pendingForget: Persona?

    /// - Parameter selection: The persona to show first; `nil` shows Me.
    init(model: AppModel, selection: String? = nil) {
        self.model = model
        _selection = ViewState(initialValue: selection)
    }

    private var book: PersonaBook { model.personas.book }
    private var selected: Persona? { book.persona(selection ?? Persona.meID) }
    private var locked: Bool { model.personas.loadError != nil }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.ros(.line)).frame(width: Theme.Stroke.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error = model.personas.loadError {
                        Callout(leadIn: "People cannot be changed.", text: error) { EmptyView() }
                    }
                    if let p = selected { detail(p) }
                }
                .padding(.horizontal, 28).padding(.vertical, 24)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.ros(.page))
        }
        .onAppear(perform: fillFields)
        .onChange(of: selection) { fillFields() }
        .onChange(of: model.personas.revision) { fillFields() }
        .alert("Add person", isPresented: $adding) {
            TextField("Name", text: $newName)
            Button("Add") { if let id = model.addPersona(name: newName) { selection = id } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { pendingDelete != nil },
                                                              set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let d = pendingDelete {
                    model.deletePersona(d.id, confirmedMeetingCount: d.refs.meetingIDs.count)
                    selection = nil
                }
            }
            .disabled(!(pendingDelete?.refs.unreadableMeetingIDs.isEmpty ?? true))
        } message: { Text(deleteMessage) }
        .confirmationDialog(mergeTitle, isPresented: Binding(get: { pendingMerge != nil },
                                                             set: { if !$0 { pendingMerge = nil } })) {
            Button("Merge", role: .destructive) {
                if let m = pendingMerge {
                    model.mergePersona(m.source.id, into: m.target.id)
                    selection = m.target.id
                }
            }
        } message: {
            Text("Every line tagged \(pendingMerge?.source.name ?? "") becomes \(pendingMerge?.target.name ?? "").")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(book.personas) { p in row(p) }
                Button("+ Add person") { newName = ""; adding = true }
                    .buttonStyle(.plain).font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.accent))
                    .padding(.horizontal, 10).padding(.top, 8)
                    .disabled(locked)
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
        }
        .frame(width: 220)
        .background(Color.ros(.panel).ignoresSafeArea())
    }

    private func row(_ p: Persona) -> some View {
        let isSelected = p.id == selected?.id
        return Button { selection = p.id; editing = false } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(p.name).font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text)).lineLimit(1)
                Text(PersonVoiceCard.listSubtitle(p)).font(Ros.font(points: 12))
                    .foregroundStyle(Color.ros(isSelected ? .text : .muted)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.ros(.focusFill) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Detail

    /// The design shows a person as facts, not fields: the name as a heading,
    /// role and notes as a two-column list. The pencil opens the fields.
    private func detail(_ p: Persona) -> some View {
        let card = PersonVoiceCard.of(p, meetings: model.listing.meetings)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text(p.name).font(Ros.font(points: 20, semibold: true)).foregroundStyle(Color.ros(.text))
                if !editing {
                    Button { fillFields(); editing = true } label: { LineIconView(icon: .pencil) }
                        .buttonStyle(IconButtonStyle())
                        .help("Edit name, role and notes")
                        .accessibilityLabel("Edit \(p.name)")
                        .disabled(locked)
                }
                Spacer(minLength: 0)
                if !p.isMe { moreMenu(p) }
            }
            if editing { editor(p) } else { facts(p) }
            voiceCard(card, person: p)
                .task(id: ClipKey(person: p.id, samples: p.voiceSamples.count)) { findClip(p) }
                .onDisappear { player.stop() }
            meetings(card)
        }
    }

    private func facts(_ p: Persona) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            fact("Role", p.role)
            fact("Notes", p.notes)
        }
        .font(Ros.font(points: 13.5))
    }

    private func fact(_ label: String, _ value: String?) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Color.ros(.muted)).frame(width: 76, alignment: .leading)
            let v = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Text(v.isEmpty ? "None" : v).foregroundStyle(Color.ros(v.isEmpty ? .dim : .text))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func moreMenu(_ p: Persona) -> some View {
        Menu {
            Menu("Merge into") {
                ForEach(book.personas.filter { $0.id != p.id }) { other in
                    Button(other.name) { pendingMerge = (p, other) }
                }
            }
            if !p.voiceSamples.isEmpty {
                Button("Forget \(p.name)'s voice…") { pendingForget = p }
            }
            Divider()
            Button("Delete \(p.name)…") {
                if let refs = model.personaReferences(p.id) { pendingDelete = (p.id, p.name, refs) }
            }
        } label: { LineIconView(icon: .dots) }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .buttonStyle(IconButtonStyle())
            .accessibilityLabel("More actions")
            .disabled(locked)
    }

    private func editor(_ p: Persona) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s3)) {
            PaperField(label: "Name", text: $name)
            PaperField(label: "Role", text: $role)
                .help("Given to the model with the name when a meeting is summarised")
            PaperField(label: "Notes", text: $notes, lines: 3)
            HStack(spacing: Ros.space(.s2)) {
                Button("Save") {
                    model.updatePersona(p.id, name: name, role: role, notes: notes)
                    editing = false
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!changed(p))
                Button("Cancel") { fillFields(); editing = false }
                    .buttonStyle(QuietButtonStyle(size: .m))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .disabled(locked)
    }

    /// What Matu has learnt about this person's voice, in plain facts.
    @ViewBuilder private func voiceCard(_ card: PersonVoiceCard, person p: Persona) -> some View {
        Group {
            if p.isMe {
                VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                    Text(card.samples == 0 ? "Voice not learnt yet"
                         : "Voice: \(card.samples) \(card.samples == 1 ? "sample" : "samples")")
                        .font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text))
                    MeVoiceSection(model: model, card: card) { playRow }
                    sampleList(p)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if card.samples == 0 {
                HStack(spacing: 12) {
                    LineIconView(icon: .wave).foregroundStyle(Color.ros(.muted))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Voice not learnt yet").font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text))
                        Text("Tag \(p.name) in a meeting and Matu learns the voice.")
                            .font(Ros.font(points: 12)).foregroundStyle(Color.ros(.muted))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let m = card.attended.first {
                        Button("Tag in \(m.title) →") { open(m) }
                            .buttonStyle(.plain).font(Ros.font(points: 13)).foregroundStyle(Color.ros(.accent))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    playButton
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Voice: \(card.samples) \(card.samples == 1 ? "sample" : "samples")")
                            .font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text))
                        Text(card.lastHeardLine(timeZone: .current) ?? playNote)
                            .font(Ros.font(points: 12)).foregroundStyle(Color.ros(.muted))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                sampleList(p)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).strokeBorder(Color.ros(.line)))
    }

    // MARK: Samples

    /// Every sample the voice was learnt from, the odd ones first, each with
    /// a play button and "Not <name>". Why: a wrong tag teaches Matu the
    /// wrong voice, and a count alone gave no way to find it.
    @ViewBuilder private func sampleList(_ p: Persona) -> some View {
        let rows = VoiceSampleReview.rows(p, meetings: model.listing.meetings)
        if !rows.isEmpty {
            let odd = rows.filter(\.isOdd).count
            let shown = showAllSamples ? rows : Array(rows.prefix(max(5, odd)))
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline).padding(.vertical, 10)
                Text(odd == 0 ? "Learnt from these meetings. Play one to check it is \(p.isMe ? "you" : firstName(p))."
                     : odd == 1 ? "One sample doesn't sound like the others. Play it, and if it isn't \(p.isMe ? "you" : firstName(p)), remove it."
                     : "\(odd) samples don't sound like the others. Play them, and remove any that aren't \(p.isMe ? "you" : firstName(p)).")
                    .font(Ros.font(points: 12)).foregroundStyle(Color.ros(.muted))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                ForEach(shown, id: \.self) { r in sampleRow(r, person: p) }
                HStack {
                    if rows.count > shown.count {
                        Button("Show all \(rows.count)") { showAllSamples = true }.buttonStyle(LinkButtonStyle())
                    }
                    Spacer(minLength: 0)
                    if !p.isMe {
                        Button("Forget voice…") { pendingForget = p }.buttonStyle(LinkButtonStyle()).disabled(locked)
                    }
                }
                .padding(.top, 8)
            }
            .confirmationDialog("Forget \(pendingForget?.name ?? "")'s voice?",
                                isPresented: Binding(get: { pendingForget != nil }, set: { if !$0 { pendingForget = nil } })) {
                Button("Forget", role: .destructive) {
                    if let f = pendingForget { player.stop(); model.forgetVoice(of: f.id) }
                    pendingForget = nil
                }
            } message: {
                Text("Matu removes every voice sample of \(pendingForget?.name ?? "this person"). Their names in meetings stay. "
                     + "Saving a meeting's tags again learns from that meeting again.")
            }
        }
    }

    private func sampleRow(_ r: VoiceSampleRow, person p: Persona) -> some View {
        let c = sampleClips[sampleKey(r.meetingID, r.segmentIndex)]
        let playing = c.map { player.playingClip == $0 } ?? false
        return HStack(spacing: 10) {
            Button {
                guard let c else { return }
                if playing { player.pause() } else { player.play(c, store: model.store) }
            } label: {
                ZStack {
                    Circle().strokeBorder(Color.ros(.edge))
                    if playing {
                        RoundedRectangle(cornerRadius: 1).fill(Color.ros(.text)).frame(width: 7, height: 7)
                    } else {
                        LineIconView(icon: .play, size: 8).foregroundStyle(Color.ros(.text)).offset(x: 0.5)
                    }
                }
                .frame(width: 22, height: 22).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(c == nil)
            .opacity(c == nil ? 0.4 : 1)
            .help(c == nil ? "This meeting's audio is no longer kept" : "Play the line this sample came from")
            .accessibilityLabel(playing ? "Stop" : "Play the sample from \(r.meeting?.title ?? "a deleted meeting")")
            VStack(alignment: .leading, spacing: 0) {
                Text(r.meeting?.title ?? "A deleted meeting").font(Ros.font(points: 13))
                    .foregroundStyle(Color.ros(r.meeting == nil ? .muted : .text)).lineLimit(1)
                if let m = r.meeting {
                    Text(LibraryGrouper(clock: SystemClock(), timeZone: .current).recentLabel(for: m))
                        .font(Ros.font(points: 11.5)).foregroundStyle(Color.ros(.muted))
                }
            }
            if r.isOdd {
                Text("Doesn't sound like the others")
                    .font(Ros.font(points: 11.5, semibold: true)).foregroundStyle(Color.ros(.needsInk))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.ros(.needsFill), in: Capsule())
                    .fixedSize()
            }
            Spacer(minLength: 8)
            Button("Not \(p.isMe ? "me" : firstName(p))") {
                guard let s = p.voiceSamples.first(where: { $0.meetingID == r.meetingID && $0.segmentIndex == r.segmentIndex })
                else { return }
                player.stop()
                model.notThisPerson(p.id, sample: s)
            }
            .buttonStyle(SmallButtonStyle(fill: .secondary))
            .disabled(locked)
            .help(r.meeting == nil ? "Removes this sample"
                  : "Untags this voice as \(p.name) in \(r.meeting!.title), which removes the sample")
        }
        .padding(.vertical, 5)
    }

    private func firstName(_ p: Persona) -> String {
        p.name.split(separator: " ").first.map(String.init) ?? p.name
    }

    private func sampleKey(_ meetingID: String, _ line: Int) -> String { "\(meetingID)#\(line)" }

    private var playNote: String {
        clip == nil ? "The audio of the meetings with samples is no longer kept, so there is nothing to play."
            : "Plays one line you tagged as this person."
    }

    /// The round play button of the design: plays one tagged line, or stops it.
    @ViewBuilder private var playButton: some View {
        let playing = clip.map { player.playingClip == $0 } ?? false
        Button {
            guard let c = clip else { return }
            if playing { player.pause() } else { player.play(c, store: model.store) }
        } label: {
            ZStack {
                Circle().fill(Color.ros(.page))
                Circle().strokeBorder(Color.ros(.edge))
                if playing {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.ros(.text)).frame(width: 9, height: 9)
                } else {
                    LineIconView(icon: .play, size: 10).foregroundStyle(Color.ros(.text)).offset(x: 1)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(clip == nil)
        .help(clip == nil ? playNote : "Plays one line you tagged as this person, so you can check it is their voice")
        .accessibilityLabel(playing ? "Stop the sample" : "Play a sample")
    }

    private func meetings(_ card: PersonVoiceCard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !card.attended.isEmpty {
                Text("MEETINGS").font(Ros.font(points: 11.5, semibold: true))
                    .tracking(Theme.tracking * 11.5).foregroundStyle(Color.ros(.muted))
                    .padding(.top, 6).padding(.bottom, 8)
                let days = LibraryGrouper(clock: SystemClock(), timeZone: .current)
                ForEach(card.attended.prefix(8), id: \.id) { m in
                    Button { open(m) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(m.title).font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text)).lineLimit(1)
                            Spacer()
                            Text(days.recentLabel(for: m)).font(Ros.font(points: 12)).foregroundStyle(Color.ros(.muted))
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.ros(.line)).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Play one of the person's tagged lines, or say why none can be played.
    @ViewBuilder private var playRow: some View {
        if let c = clip {
            HStack(spacing: Ros.space(.s2)) {
                playButton
                Text("\(Int((c.end - c.start).rounded())) s from \(title(of: c.meetingID))")
                    .rosText(.xs, .muted).lineLimit(1)
            }
        } else {
            Text("The audio of the meetings with samples is no longer kept, so there is nothing to play.")
                .rosText(.xs, .muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct ClipKey: Hashable { let person: String; let samples: Int }

    private func findClip(_ p: Persona) {
        player.pause()
        showAllSamples = false
        let store = model.store
        let meetings = model.listing.meetings
        var transcripts: [String: [TranscriptSegment]?] = [:]
        let transcript: (String) -> [TranscriptSegment]? = { id in
            if let t = transcripts[id] { return t }
            let t = (try? store.loadTranscript(id: id)) ?? nil
            transcripts[id] = t
            return t
        }
        let hasAudio: (String) -> Bool = { id in
            [MeetingFile.micAudio, .systemAudio].contains { f in
                (try? store.url(for: f, meetingID: id)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            }
        }
        clip = VoiceClip.pick(p, meetings: meetings, transcript: transcript, hasAudio: hasAudio)
        var clips: [String: VoiceClip] = [:]
        for s in p.voiceSamples where !VoiceSignature.isSignature(s) {
            var one = p
            one.voiceSamples = [s]
            if let c = VoiceClip.pick(one, meetings: meetings, transcript: transcript, hasAudio: hasAudio) {
                clips[sampleKey(s.meetingID, s.segmentIndex)] = c
            }
        }
        sampleClips = clips
    }

    private func title(of id: String) -> String {
        model.listing.meetings.first { $0.id == id }?.title ?? "a meeting"
    }

    private func open(_ m: Meeting) {
        model.selectedMeetingID = m.id
        WindowRouter.shared.open("library")
    }

    private func changed(_ p: Persona) -> Bool {
        name != p.name || role != (p.role ?? "") || notes != (p.notes ?? "")
    }

    private var deleteTitle: String { "Delete \(pendingDelete?.name ?? "")?" }

    private var deleteMessage: String {
        guard let d = pendingDelete else { return "" }
        if !d.refs.unreadableMeetingIDs.isEmpty {
            return "Some meetings' speaker tags could not be read, so this person cannot be deleted yet."
        }
        let n = d.refs.meetingIDs.count
        return n == 0 ? "No meeting is tagged with this person."
            : "\(n) meeting\(n == 1 ? " is" : "s are") tagged with this person. Their lines go back to the track's name."
    }

    private var mergeTitle: String { "Merge \(pendingMerge?.source.name ?? "") into \(pendingMerge?.target.name ?? "")?" }

    private func fillFields() {
        guard let p = selected else { return }
        name = p.name
        role = p.role ?? ""
        notes = p.notes ?? ""
    }
}

/// A labelled text field on the page: the label small and muted above, the
/// field on the raised fill with a hairline edge, as the transcript's Find field.
struct PaperField: View {
    let label: String
    @Binding var text: String
    var lines: Int = 1

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s1)) {
            Text(label).rosText(.s, .muted)
            Group {
                if lines > 1 {
                    TextField("", text: $text, axis: .vertical).lineLimit(lines...(lines * 2))
                } else {
                    TextField("", text: $text)
                }
            }
            .textFieldStyle(.plain).font(Ros.font(.m)).foregroundStyle(Color.ros(.text))
            .padding(.horizontal, Ros.space(.s3)).padding(.vertical, Ros.space(.s2))
            .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small).stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
            .accessibilityLabel(label)
        }
    }
}
