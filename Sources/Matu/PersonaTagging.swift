import AppKit
import MatuCore
import SwiftUI

// Personas in the app: the app-side state, AppModel actions, and
// the per-meeting "Tag speakers" sheet. The management list is in
// PersonasView.swift.

/// The persona book as the app shows it. Held by ``AppModel`` as `personas`.
@MainActor @Observable
final class PersonaModel {
    /// The current book; just Me until `personas.json` is read.
    private(set) var book = PersonaBook()
    /// Why `personas.json` could not be read. While set, the book is not
    /// saved over, so a corrupt or newer file is never replaced.
    private(set) var loadError: String?

    /// Bumped whenever tags or personas change, so views re-read the files.
    private(set) var revision = 0

    func load(from store: MeetingStore) {
        do {
            book = try PersonaStore(root: store.root).load()
            loadError = nil
        } catch {
            book = PersonaBook()
            loadError = String(describing: error)
        }
        revision += 1
    }

    fileprivate func set(_ book: PersonaBook) {
        self.book = book
        revision += 1
    }

    fileprivate func touch() { revision += 1 }
}

extension AppModel {
    var personaDirectory: PersonaDirectory { PersonaDirectory(store: store) }

    /// Reads `personas.json`; call at launch and when the meetings folder changes.
    func loadPersonas() { personas.load(from: store) }

    /// Adds a persona and saves the book.
    /// - Returns: The new persona's id, or `nil` after showing the error.
    @discardableResult
    func addPersona(name: String, role: String? = nil, notes: String? = nil) -> String? {
        changeBook { book in try book.add(name: name, role: role, notes: notes, now: Date()).id }
    }

    /// Renames or edits a persona (Me included) and saves the book.
    func updatePersona(_ id: String, name: String, role: String?, notes: String?) {
        _ = changeBook { book in try book.update(id, name: name, role: role, notes: notes, now: Date()) }
        refreshLibrary()
    }

    /// The meetings that tag a persona, for the delete confirmation.
    func personaReferences(_ id: String) -> PersonaReferences? {
        do { return try personaDirectory.references(to: id) } catch { show(error); return nil }
    }

    /// Deletes a persona after the user confirmed `confirmedMeetingCount`.
    func deletePersona(_ id: String, confirmedMeetingCount: Int) {
        guard personas.loadError == nil else { return show(PersonaBookUnreadable(reason: personas.loadError!)) }
        do {
            personas.set(try personaDirectory.delete(id, confirmedMeetingCount: confirmedMeetingCount))
        } catch { show(error) }
    }

    /// Merges `source` into `target` across every meeting.
    func mergePersona(_ source: String, into target: String) {
        guard personas.loadError == nil else { return show(PersonaBookUnreadable(reason: personas.loadError!)) }
        do { personas.set(try personaDirectory.merge(source, into: target)) } catch { show(error) }
    }

    /// A meeting's speaker tags; `nil` when it has none. Shows the error when
    /// `speakers.json` cannot be read.
    func speakerAssignments(_ meetingID: String) -> SpeakerAssignments? {
        do { return try store.loadSpeakerAssignments(id: meetingID) } catch { show(error); return nil }
    }

    /// Validates and saves a meeting's tags and re-renders its transcript.md.
    /// - Returns: Whether they were saved.
    @discardableResult
    func saveAssignments(_ a: SpeakerAssignments, meetingID: String) -> Bool {
        do {
            let problems = try personaDirectory.saveAssignments(a, meetingID: meetingID,
                                                                enrolVoices: settings.recogniseVoices)
            personas.touch()
            if !problems.isEmpty { show(VoiceEnrolmentProblems(problems: problems)) }
            return true
        } catch { show(error); return false }
    }

    /// "Not this person": untags the voice a sample came from in its
    /// meeting and saves, so the sample goes and does not come back.
    func notThisPerson(_ personaID: String, sample: VoiceSample) {
        guard personas.loadError == nil else { show(PersonaBookUnreadable(reason: personas.loadError!)); return }
        do {
            try personaDirectory.notThisPerson(personaID, sample: sample, enrolVoices: settings.recogniseVoices)
        } catch { show(error) }
        loadPersonas()
    }

    /// Removes every voice sample of one person; their tags in meetings stay.
    func forgetVoice(of personaID: String) {
        _ = changeBook { $0 = VoiceSampleReview.forgetting(personaID, in: $0) }
    }

    /// The meeting's voices.json, or `nil` when it has none or it cannot be read.
    func meetingVoices(_ meetingID: String) -> MeetingVoices? {
        (try? store.loadVoices(id: meetingID)) ?? nil
    }

    /// Suggestions for a meeting; never applied without the user.
    func tagSuggestions(for meeting: Meeting, transcript: [TranscriptSegment],
                        current: SpeakerAssignments?) -> TagSuggestions {
        let history = (try? personaDirectory.history()) ?? []
        return TagSuggester.suggestions(for: meeting, transcript: transcript, current: current,
                                        book: personas.book, history: history,
                                        voices: meetingVoices(meeting.id))
    }

    /// One display name per transcript line: persona tags over `base`
    /// (the screenplay's per-track names). Hook for `ScreenplayView`.
    func lineNames(_ meeting: Meeting, segments: [TranscriptSegment], base: [Speaker: String]) -> [String] {
        _ = personas.revision
        let tags = try? store.loadSpeakerAssignments(id: meeting.id)
        let found = meetingVoices(meeting.id)
        let book = personas.book
        return SpeakerAttribution(transcript: segments, assignments: tags ?? nil, book: book, baseNames: base,
                                  voiceNames: LineVoices(transcript: segments, voices: found).names,
                                  voicePersonas: RosterMatcher.lines(of: meeting, transcript: segments,
                                                                     voices: found, book: book),
                                  present: Roster.people(of: meeting, in: book)).names
    }

    /// A summary with action-item owners shown by their current persona names.
    func summaryWithPersonaNames(_ id: String) -> Summary? {
        summary(for: id)?.withCurrentPersonaNames(personas.book)
    }

    func changeBook<T>(_ change: (inout PersonaBook) throws -> T) -> T? {
        guard personas.loadError == nil else {
            show(PersonaBookUnreadable(reason: personas.loadError!))
            return nil
        }
        var book = personas.book
        do {
            let result = try change(&book)
            try PersonaStore(root: store.root).save(book)
            personas.set(book)
            return result
        } catch {
            show(error)
            return nil
        }
    }
}

/// Shown instead of saving over an unreadable `personas.json`.
/// Tags were saved but some voices could not be learnt from them.
struct VoiceEnrolmentProblems: Error, CustomStringConvertible {
    let problems: [VoiceEnrolmentProblem]
    var description: String {
        "Tags saved. Voices not learnt: " + problems.map(\.description).joined(separator: " ")
    }
}

/// Shown instead of a tagging change while `personas.json` cannot be read,
/// so the unreadable file is never overwritten.
struct PersonaBookUnreadable: Error, CustomStringConvertible {
    let reason: String
    var description: String { "People cannot be changed until personas.json can be read: \(reason)" }
}

// MARK: - Tag speakers sheet

/// The per-meeting tagging sheet: a persona per track, overrides per line,
/// suggestions to accept, and a persona created inline.
///
/// Hook-in: `.sheet(isPresented: $tagging) { SpeakerTaggingSheet(model: model, meeting: meeting) }`.
struct SpeakerTaggingSheet: View {
    let model: AppModel
    let meeting: Meeting
    @Environment(\.dismiss) private var dismiss

    @ViewState private var segments: [TranscriptSegment] = []
    @ViewState private var draft = SpeakerAssignments()
    @ViewState private var suggestions = TagSuggestions(tracks: [], people: [])
    @ViewState private var voices: MeetingVoices?
    @ViewState private var selectedLines: Set<Int> = []
    /// The line last clicked, for shift-click ranges.
    @ViewState private var anchorLine: Int?
    @ViewState private var loaded = false

    /// Where a persona created inline goes once it exists.
    private enum NewTarget: Equatable { case track(Speaker), voice(VoiceKey), lines, none }
    @ViewState private var newTarget: NewTarget = .none
    @ViewState private var newName = ""
    @ViewState private var newRole = ""

    /// Picker tags that are not persona ids.
    private static let unset = "", newPerson = "\u{0}new", several = "\u{0}several"

    private var book: PersonaBook { model.personas.book }
    private var tracks: [Speaker] { Speaker.allCases.filter { t in segments.contains { $0.speaker == t } } }
    private var unknownPeople: [PersonSuggestion] { suggestions.people.filter { $0.personaID == nil } }
    private var lineVoices: LineVoices { LineVoices(transcript: segments, voices: voices) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Ros.space(.s5)) {
                VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                    Text("Tag who spoke").rosText(.l, semibold: true)
                    Text("Name each track or voice. To fix single lines, select them below and press a number. "
                         + "The transcript text is not changed.")
                        .rosText(.s, .muted).fixedSize(horizontal: false, vertical: true)
                }
                if segments.isEmpty {
                    Text("No transcript yet.").rosText(.m, .muted)
                } else {
                    trackRows
                    let summaries = lineVoices.summaries(transcript: segments, assignments: draft)
                    if !summaries.isEmpty { voiceRows(summaries) }
                    if !suggestions.tracks.isEmpty || !suggestions.voices.isEmpty || !unknownPeople.isEmpty
                        || !(voices?.failures.isEmpty ?? true) { suggestionRows }
                }
            }
            .padding([.horizontal, .top], Ros.space(.s6))
            .padding(.bottom, Ros.space(.s5))
            if !segments.isEmpty { lineList }
            footer
        }
        .frame(minWidth: 600, idealWidth: 680, minHeight: 560, idealHeight: 760)
        .background(Color.ros(.page))
        .onAppear(perform: load)
        .alert("New person", isPresented: Binding(get: { newTarget != .none }, set: { if !$0 { newTarget = .none } })) {
            TextField("Name", text: $newName)
            TextField("Role", text: $newRole)
            Button("Add") { createInline() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Sections

    private var trackRows: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            ForEach(tracks, id: \.self) { track in
                Picker(selection: trackBinding(track)) {
                    if track != .me { Text("Not identified").tag(Self.unset) }
                    ForEach(book.personas) { p in Text(p.name).tag(p.id) }
                    Divider()
                    Text("New person…").tag(Self.newPerson)
                } label: {
                    Text(track.label).rosText(.m, .muted).frame(width: 120, alignment: .leading)
                }
                .fixedSize()
                .help("Who is on the \(track.label) track")
            }
        }
    }

    /// One picker per voice, so a whole voice is tagged in one choice; on
    /// save, each tagged voice becomes a voice sample of its person.
    private func voiceRows(_ summaries: [VoiceSummary]) -> some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            ForEach(summaries, id: \.label) { v in
                HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s2)) {
                    HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s2)) {
                        Text(v.label).rosText(.m, .muted)
                        Text(Self.speakingTime(v.seconds)).rosText(.xs, .dim).monospacedDigit()
                    }
                    .frame(width: 120, alignment: .leading)
                    Picker(selection: voiceBinding(v)) {
                        Text("Not identified").tag(Self.unset)
                        if v.tag == .several { Text("Several people").tag(Self.several) }
                        ForEach(book.personas) { p in Text(p.name).tag(p.id) }
                        Divider()
                        Text("New person…").tag(Self.newPerson)
                    } label: { EmptyView() }
                        .labelsHidden()
                        .fixedSize()
                        .help("Who \(v.label) is. Saving keeps a sample of this voice for later meetings.")
                    Text("\(TimeFormat.clock(v.sampleStart))  \(v.sample)")
                        .padding(.leading, Ros.space(.s2))
                        .rosText(.s, .muted).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(v.sample)
                }
            }
        }
    }

    private static func speakingTime(_ seconds: Double) -> String {
        seconds >= 60 ? "\(Int((seconds / 60).rounded())) min" : "\(Int(seconds.rounded())) s"
    }

    private var suggestionRows: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            ForEach(suggestions.tracks, id: \.self) { s in
                suggestionRow(title: "\(s.track.label) may be \(s.name)", detail: reason(s.reason), action: "Accept",
                              icon: "checkmark") {
                    draft = suggestions.applying(s, to: draft)
                    refreshSuggestions()
                }
            }
            ForEach(suggestions.voices, id: \.self) { s in
                suggestionRow(title: "\(s.label) may be \(s.name)", detail: "Sounds like \(s.name)", action: "Accept",
                              icon: "checkmark") {
                    do { draft = try suggestions.applying(s, to: draft, transcript: segments) } catch { model.show(error) }
                    refreshSuggestions()
                }
                .help("\(s.lines.count) untagged lines in this voice")
            }
            ForEach(voices?.failures ?? [], id: \.self) { f in
                failureRow(f)
            }
            ForEach(unknownPeople, id: \.self) { p in
                suggestionRow(title: "\(p.name) was invited", detail: "Not in People yet", action: "Add",
                              icon: "person.badge.plus") {
                    if model.addPersona(name: p.name) != nil { refreshSuggestions() }
                }
            }
        }
    }

    private func suggestionRow(title: String, detail: String, action: String, icon: String,
                               perform: @escaping () -> Void) -> some View {
        HStack(spacing: Ros.space(.s4)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).rosText(.m)
                Text(detail).rosText(.s, .muted)
            }
            Spacer(minLength: Ros.space(.s4))
            Button(action: perform) { Label(action, systemImage: icon) }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(.leading, Ros.space(.s4)).padding(.trailing, Ros.space(.s3)).padding(.vertical, Ros.space(.s3))
        .background(Color.ros(.band), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
    }

    private func failureRow(_ f: VoiceFailure) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s3)) {
            Image(systemName: "waveform.slash").foregroundStyle(Color.ros(.badMark))
            VStack(alignment: .leading, spacing: 2) {
                Text("Voices not found on \(f.track.label)").rosText(.m)
                Text(f.message).rosText(.s, .muted).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s3))
        .background(Color.ros(.band), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .help(f.message)
    }

    private var lineList: some View {
        let names = SpeakerAttribution(meeting: meeting, transcript: segments, assignments: draft, book: book,
                                       voices: voices).names
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Ros.space(.s4)) {
                Text("Lines").rosText(.s, .muted)
                    .help("Click a line to select it, shift-click to select a range")
                Spacer()
                if !selectedLines.isEmpty {
                    Button("Clear") { selectedLines = [] }.buttonStyle(QuietButtonStyle())
                }
                Menu {
                    Button("The track's person") { tagSelected(nil) }
                    Divider()
                    ForEach(book.personas) { p in Button(p.name) { tagSelected(p.id) } }
                    Divider()
                    Button("New person…") { begin(.lines) }
                } label: { Label("Tag as", systemImage: "person.crop.circle") }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
                    .disabled(selectedLines.isEmpty)
            }
            .padding(.horizontal, Ros.space(.s6)).padding(.bottom, Ros.space(.s2))
            Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(segments.indices, id: \.self) { i in lineRow(i, name: names[i]) }
                }
                .padding(.horizontal, Ros.space(.s5)).padding(.vertical, Ros.space(.s2))
            }
            .frame(minHeight: 200)
        }
    }

    /// The people offered on the number keys: those present, in order.
    private var numbered: [Persona] {
        Array(SpeakerFix.choices(present: Roster.people(of: meeting, in: book).map(\.id), book: book)
            .present.prefix(9))
    }

    private func click(_ i: Int) {
        if NSEvent.modifierFlags.contains(.shift), let a = anchorLine {
            selectedLines.formUnion(min(a, i)...max(a, i))
        } else if selectedLines.contains(i) {
            selectedLines.remove(i)
        } else {
            selectedLines.insert(i)
        }
        anchorLine = i
    }

    private func lineRow(_ i: Int, name: String) -> some View {
        let on = selectedLines.contains(i)
        let own = draft.personaID(forLine: i) != nil
        return Button {
            click(i)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s3)) {
                Text(TimeFormat.clock(segments[i].start)).font(Ros.font(.xs).monospacedDigit())
                    .foregroundStyle(Color.ros(.accent)).frame(width: 40, alignment: .leading)
                Text(name).rosText(.s, own ? .text : .muted, semibold: own).lineLimit(1)
                    .frame(width: 110, alignment: .leading)
                Text(segments[i].text).rosText(.m).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Ros.space(.s2)).padding(.vertical, Ros.space(.s2))
            .background(on ? Color.ros(.focusWash) : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline)
            HStack(spacing: Ros.space(.s2)) {
                footerStatus
                Spacer()
                Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }
                    .buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button { if model.saveAssignments(draft, meetingID: meeting.id) { dismiss() } } label: {
                    Label("Save", systemImage: "checkmark")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(segments.isEmpty)
                Button {
                    if model.saveAssignments(draft, meetingID: meeting.id) {
                        let id = meeting.id, template = meeting.templateID
                        Task { await model.summarizeAgain(id, templateID: template) }
                        dismiss()
                    }
                } label: { Label { Text("Save & summarise") } icon: { GlyphIcon(glyph: .summarizeAgain) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(segments.isEmpty)
            }
            .padding(.horizontal, Ros.space(.s6)).padding(.vertical, Ros.space(.s4))
        }
    }

    /// What the number keys do right now, and the hidden buttons that
    /// carry them.
    @ViewBuilder private var footerStatus: some View {
        let people = numbered
        if selectedLines.isEmpty {
            Text("Select lines to tag them one by one").rosText(.s, .muted)
        } else {
            let n = selectedLines.count
            Text(people.isEmpty ? "\(n) \(n == 1 ? "line" : "lines") selected"
                 : "\(n) \(n == 1 ? "line" : "lines") selected · press 1–\(people.count)")
                .rosText(.s, semibold: true)
                .help(people.enumerated().map { "\($0.offset + 1) \($0.element.name)" }.joined(separator: ", "))
            ForEach(Array(people.enumerated()), id: \.element.id) { k, p in
                Button("") { tagSelected(p.id) }
                    .keyboardShortcut(KeyEquivalent(Character("\(k + 1)")), modifiers: [])
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
        }
    }

    // MARK: Pieces

    private func trackBinding(_ track: Speaker) -> Binding<String> {
        Binding(get: {
            draft.tracks[track] ?? (track == .me ? Persona.meID : Self.unset)
        }, set: { value in
            if value == Self.newPerson { return begin(.track(track)) }
            let id: String? = value == Self.unset || (track == .me && value == Persona.meID) ? nil : value
            draft.assignTrack(track, to: id)
            refreshSuggestions()
        })
    }

    private func voiceBinding(_ v: VoiceSummary) -> Binding<String> {
        Binding(get: {
            switch v.tag {
            case .none: return Self.unset
            case .person(let id): return id
            case .several: return Self.several
            }
        }, set: { value in
            if value == Self.several { return }
            if value == Self.newPerson { return begin(.voice(v.voice)) }
            tagVoice(v.voice, value == Self.unset ? nil : value)
        })
    }

    private func tagVoice(_ voice: VoiceKey, _ id: String?) {
        do { try draft.assign(voice: voice, to: id, lineVoices: lineVoices, in: segments) } catch { model.show(error) }
        refreshSuggestions()
    }

    private func tagSelected(_ id: String?) {
        try? draft.assign(lines: Array(selectedLines), to: id, in: segments)
        selectedLines = []
    }

    private func reason(_ r: TrackSuggestion.Reason) -> String {
        switch r {
        case .sameEvent: return "Tagged so in an earlier meeting of this event"
        case .sameTitle: return "Tagged so in an earlier meeting with this title"
        case .attendee: return "The only other person invited"
        }
    }

    private func begin(_ target: NewTarget) {
        newName = ""
        newRole = ""
        newTarget = target
    }

    private func createInline() {
        let target = newTarget
        newTarget = .none
        guard let id = model.addPersona(name: newName, role: newRole) else { return }
        switch target {
        case .track(let t): draft.assignTrack(t, to: id)
        case .voice(let v): tagVoice(v, id)
        case .lines: tagSelected(id)
        case .none: break
        }
        refreshSuggestions()
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        segments = (try? model.store.loadTranscript(id: meeting.id) ?? nil) ?? []
        draft = (model.speakerAssignments(meeting.id) ?? SpeakerAssignments()).droppingStaleLines(for: segments)
        voices = model.meetingVoices(meeting.id)
        refreshSuggestions()
    }

    private func refreshSuggestions() {
        suggestions = model.tagSuggestions(for: meeting, transcript: segments, current: draft)
    }
}
