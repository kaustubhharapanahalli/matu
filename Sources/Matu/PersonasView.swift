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
                VStack(alignment: .leading, spacing: Ros.space(.s5)) {
                    if let error = model.personas.loadError {
                        Callout(leadIn: "People cannot be changed.", text: error) { EmptyView() }
                    }
                    if let p = selected { editor(p) }
                }
                .padding(Ros.space(.s6))
                .frame(maxWidth: 520, alignment: .leading)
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
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                    ForEach(book.personas) { p in row(p) }
                }
                .padding(Ros.space(.s3))
            }
            Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
            Button { newName = ""; adding = true } label: { Label("Add person", systemImage: "person.badge.plus") }
                .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
                .disabled(locked)
                .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s3))
        }
        .frame(width: 240)
        .background(Color.ros(.panel))
    }

    private func row(_ p: Persona) -> some View {
        let isSelected = p.id == selected?.id
        return Button { selection = p.id } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).rosText(.m, semibold: isSelected).lineLimit(1)
                let sub = [p.role ?? (p.isMe ? "You" : nil), p.voiceSamples.isEmpty ? nil : "voice learnt"]
                    .compactMap { $0 }.joined(separator: " · ")
                if !sub.isEmpty { Text(sub).rosText(.s, .muted).lineLimit(1) }
            }
            .padding(.horizontal, Ros.space(.s3)).padding(.vertical, Ros.space(.s2))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.ros(.band) : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Editor

    private func editor(_ p: Persona) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s5)) {
            PaperField(label: "Name", text: $name)
            PaperField(label: "Role", text: $role)
                .help("Given to the model with the name when a meeting is summarised")
            PaperField(label: "Notes", text: $notes, lines: 3)
            voiceCard(PersonVoiceCard.of(p, meetings: model.listing.meetings), isMe: p.isMe)
                .task(id: ClipKey(person: p.id, samples: p.voiceSamples.count)) { findClip(p) }
                .onDisappear { player.stop() }
            HStack(spacing: Ros.space(.s2)) {
                Button { model.updatePersona(p.id, name: name, role: role, notes: notes) } label: {
                    Label("Save", systemImage: "checkmark")
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!changed(p))
                Spacer(minLength: Ros.space(.s4))
                if !p.isMe {
                    Menu {
                        ForEach(book.personas.filter { $0.id != p.id }) { other in
                            Button(other.name) { pendingMerge = (p, other) }
                        }
                    } label: { Label("Merge into", systemImage: "arrow.triangle.merge") }
                        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                        .buttonStyle(QuietButtonStyle(size: .m))
                        .help("Move every tag of this person to someone else")
                    Button {
                        if let refs = model.personaReferences(p.id) { pendingDelete = (p.id, p.name, refs) }
                    } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(QuietButtonStyle(size: .m))
                }
            }
            .disabled(locked)
            .padding(.top, Ros.space(.s2))
        }
    }

    /// What Matu has learnt about this person's voice, in plain facts, and
    /// the meetings they were at.
    private func voiceCard(_ card: PersonVoiceCard, isMe: Bool) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text("VOICE").font(Ros.font(.xs, semibold: true))
                .tracking(Theme.tracking * Theme.TypeSize.xs.points).foregroundStyle(Color.ros(.muted))
            if isMe {
                Text("Your lines come from the microphone track, so Matu does not need your voice.").rosText(.s, .muted)
            } else if card.samples == 0 {
                Text("Not learnt yet. Tag this person in a meeting's transcript and Matu keeps a sample.")
                    .rosText(.s, .muted).fixedSize(horizontal: false, vertical: true)
                if let m = card.attended.first {
                    Button("Tag them in \(m.title) →") { open(m) }.buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                }
            } else {
                Text("\(card.samples) \(card.samples == 1 ? "sample" : "samples")"
                     + (card.lastHeard.map { " · last heard in \($0.title), \($0.createdAt.formatted(date: .abbreviated, time: .omitted))" } ?? ""))
                    .rosText(.s).fixedSize(horizontal: false, vertical: true)
                playRow
            }
            if !card.attended.isEmpty {
                Text("MEETINGS").font(Ros.font(.xs, semibold: true))
                    .tracking(Theme.tracking * Theme.TypeSize.xs.points).foregroundStyle(Color.ros(.muted))
                    .padding(.top, Ros.space(.s2))
                ForEach(card.attended.prefix(8), id: \.id) { m in
                    Button { open(m) } label: {
                        HStack {
                            Text(m.title).rosText(.s).lineLimit(1)
                            Spacer()
                            Text(m.createdAt.formatted(date: .abbreviated, time: .omitted)).rosText(.xs, .muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(Ros.space(.s3))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ros(.band), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
    }

    /// Play one of the person's tagged lines, or say why none can be played.
    @ViewBuilder private var playRow: some View {
        if let c = clip {
            let playing = player.playingClip == c
            HStack(spacing: Ros.space(.s2)) {
                Button {
                    if playing { player.pause() } else { player.play(c, store: model.store) }
                } label: {
                    Label(playing ? "Stop" : "Play a sample", systemImage: playing ? "stop.fill" : "play.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("Plays one line you tagged as this person, so you can check it is their voice")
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
        let store = model.store
        clip = VoiceClip.pick(p, meetings: model.listing.meetings,
                              transcript: { try? store.loadTranscript(id: $0) },
                              hasAudio: { id in
                                  [MeetingFile.micAudio, .systemAudio].contains { f in
                                      (try? store.url(for: f, meetingID: id))
                                          .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                                  }
                              })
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
