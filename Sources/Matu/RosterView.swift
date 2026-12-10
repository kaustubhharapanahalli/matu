import AppKit
import MatuCore
import SwiftUI

// "Who was here?": after a recording stops, Matu asks who was there before
// it transcribes, so the voice split uses the right number of voices and the
// summary uses the right names (``Roster``). The same question can be asked
// again for any meeting from the library: Save changes only the names, and
// "Save and process again" also transcribes and summarises it again.

/// One open "Who was here?" question.
struct RosterQuestion: Identifiable {
    let id = UUID()
    let meetingID: String
    let meetingTitle: String
    /// `true` right after a recording: processing waits for the answer.
    let afterRecording: Bool
    /// The template that earlier meetings like this one used, if any.
    let templateID: String?
    /// The rows, the user first (``RosterSuggester``).
    var rows: [RosterCandidate]
    /// Why the last answer could not be saved.
    var problem: String?

    var choices: [RosterChoice] { RosterCandidate.choices(rows) }
}

/// How a "Who was here?" question ended.
enum RosterAnswer {
    /// Closed, skipped or timed out: nothing was saved.
    case skipped
    /// Names saved; the transcript and summary stay as they are.
    case saved
    /// Names saved, and the user asked to transcribe and summarise again.
    case savedAndRedo
}

/// How long processing waits for an answer before going on without one.
/// Why: a recording left unanswered while the user is away should still be
/// transcribed; the question can be asked again from the library.
private let rosterWaitLimit: Duration = .seconds(10 * 60)

extension AppModel {
    /// Asks "Who was here?" for a meeting and waits for the answer or a skip.
    /// - Parameters:
    ///   - meetingID: The meeting.
    ///   - afterRecording: Whether the question follows a recording (and is
    ///     then skipped when the setting is off).
    /// - Returns: How the question ended.
    @discardableResult
    func askWhoWasHere(_ meetingID: String, afterRecording: Bool = true) async -> RosterAnswer {
        if afterRecording, !settings.askWhoWasHere { return .skipped }
        guard let meeting = try? store.load(id: meetingID) else { return .skipped }
        let s = RosterSuggester.suggestions(for: meeting, book: personas.book, earlier: listing.meetings,
                                            history: (try? personaDirectory.history()) ?? [])
        finishRosterQuestion(.skipped)
        let question = RosterQuestion(meetingID: meetingID, meetingTitle: meeting.title,
                                      afterRecording: afterRecording, templateID: s.templateID, rows: s.candidates)
        rosterQuestion = question
        WindowRouter.shared.open("roster")
        let limit = Task { [weak self] in
            try? await Task.sleep(for: rosterWaitLimit)
            if !Task.isCancelled, self?.rosterQuestion?.id == question.id { self?.finishRosterQuestion(.skipped) }
        }
        defer { limit.cancel() }
        let answered: RosterAnswer = await withCheckedContinuation { c in
            rosterWaiter = { c.resume(returning: $0) }
        }
        return answered
    }

    /// Asks again for a meeting in the library. Save only changes the names;
    /// "Save and process again" also transcribes and summarises again.
    func reaskWhoWasHere(_ meetingID: String) async {
        guard !processingIDs.contains(meetingID) else { return }
        if await askWhoWasHere(meetingID, afterRecording: false) == .savedAndRedo { await process(meetingID) }
    }

    /// Saves the answer: the people present on the meeting, new names in the
    /// book, and the suggested template when the meeting has none.
    /// - Parameter redo: Whether to transcribe and summarise again afterwards.
    func answerWhoWasHere(redo: Bool = false) {
        guard var q = rosterQuestion else { return }
        do {
            let meeting = try store.load(id: q.meetingID)
            var problem: (any Error)?
            let saved: Meeting? = changeBook { book in
                do { return try Roster.confirm(q.choices, on: meeting, book: &book, now: Date()) } catch {
                    problem = error
                    throw error
                }
            }
            guard var m = saved else {
                q.problem = problem.map { String(describing: $0) } ?? "People cannot be changed now."
                rosterQuestion = q
                return
            }
            if m.templateID == nil, let t = q.templateID, catalog.template(t) != nil { m.templateID = t }
            try store.save(m)
            refreshLibrary()
            finishRosterQuestion(redo ? .savedAndRedo : .saved)
        } catch {
            q.problem = String(describing: error)
            rosterQuestion = q
        }
    }

    /// Closes the question; processing goes on as before.
    func skipWhoWasHere() { finishRosterQuestion(.skipped) }

    private func finishRosterQuestion(_ answer: RosterAnswer) {
        rosterQuestion = nil
        let w = rosterWaiter
        rosterWaiter = nil
        w?(answer)
    }

    /// Where a row came from, under its name.
    func rosterNote(_ source: RosterCandidate.Source) -> String? {
        switch source {
        case .me: return nil
        case .typed: return nil
        case .saved: return "Saved for this meeting"
        case .calendar: return "From the calendar"
        case .earlierMeeting(let id):
            return listing.meetings.first { $0.id == id }.map { "Was at \($0.title)" } ?? "Was at an earlier meeting"
        }
    }
}

/// The "Who was here?" window.
struct RosterView: View {
    let model: AppModel
    @ViewState private var newName = ""
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if let q = model.rosterQuestion { form(q) } else { empty }
        }
        .background(Color.ros(.page))
        .onChange(of: model.rosterQuestion?.id) { old, new in
            // Answered, skipped or timed out elsewhere: close the window.
            if old != nil, new == nil { dismissWindow(id: "roster") }
        }
        .onDisappear { model.skipWhoWasHere() }
    }

    private var empty: some View {
        Text("Nothing to answer.").rosText(.m, .muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func form(_ q: RosterQuestion) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                Text("Who was here?").rosText(.xl, semibold: true)
                Text(q.meetingTitle).rosText(.m, .muted).lineLimit(2)
                Text(RosterPrompt.explanation(model.voiceRecognition))
                    .rosText(.s, .muted).fixedSize(horizontal: false, vertical: true)
                if let setup = RosterPrompt.setupTitle(model.voiceRecognition) {
                    HStack(spacing: Ros.space(.s2)) {
                        Button(setup) { Task { await model.setUpVoiceRecognition() } }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(model.voiceModelsDownloading)
                            .help("Downloads the voice models only when you click (about 22 MB), then turns on Recognise voices.")
                        if model.voiceModelsDownloading { ProgressView().controlSize(.small) }
                    }
                    .padding(.top, Ros.space(.s1))
                }
            }
            .padding(Ros.space(.s6))

            ScrollView {
                VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                    let lit = highlighted(q)
                    ForEach(Array(q.rows.enumerated()), id: \.offset) { i, row in
                        rowView(row, at: i)
                            .padding(.horizontal, Ros.space(.s2))
                            .background(row.personaID.map(lit.contains) == true ? Color.ros(.focusWash) : .clear,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                    }
                    HStack(spacing: Ros.space(.s2)) {
                        TextField("Add a name", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addName)
                        Button("Add", action: addName)
                            .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
                            .disabled(newName.allSatisfy { $0.isWhitespace })
                        peopleMenu(q)
                    }
                    .padding(.top, Ros.space(.s3))
                    typedMatches(q)
                }
                .padding(.horizontal, Ros.space(.s6))
            }

            if !q.afterRecording {
                Text("\u{201C}Save and process again\u{201D} transcribes and summarises again, replacing both.")
                    .rosText(.xs, .muted).padding(.horizontal, Ros.space(.s6)).padding(.top, Ros.space(.s3))
            }
            if let p = q.problem {
                Text(p).rosText(.s, .badInk).padding(.horizontal, Ros.space(.s6)).padding(.top, Ros.space(.s3))
            }
            Rectangle().fill(Color.ros(.line)).frame(height: Theme.Stroke.hairline).padding(.top, Ros.space(.s4))
            HStack(spacing: Ros.space(.s3)) {
                Text(count(q)).rosText(.s, .muted).lineLimit(1)
                Spacer()
                let b = RosterPrompt.buttons(afterRecording: q.afterRecording)
                Button(q.afterRecording ? "Skip" : "Cancel") { model.skipWhoWasHere() }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
                    .keyboardShortcut(.cancelAction)
                    .help(q.afterRecording ? "Transcribe without names" : "Close without changing anything")
                if let redo = b.reprocess {
                    Button(redo) { model.answerWhoWasHere(redo: true) }
                        .buttonStyle(SecondaryButtonStyle())
                        .fixedSize()
                        .disabled(q.choices.isEmpty)
                        .help("Transcribes and summarises again, replacing both")
                }
                Button(b.primary) { model.answerWhoWasHere() }
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.defaultAction)
                    .disabled(q.choices.isEmpty)
                    .help(q.afterRecording ? "Save these names and transcribe" : "Save these names; the transcript and summary stay as they are")
            }
            .padding(Ros.space(.s6))
        }
    }

    /// Everyone saved in People who is not ticked yet, to pick from.
    private func peopleMenu(_ q: RosterQuestion) -> some View {
        let people = RosterCandidate.matches("", rows: q.rows, book: model.personas.book, limit: .max)
        return Menu {
            ForEach(people, id: \.id) { p in
                Button(p.role.map { "\(p.name) · \($0)" } ?? p.name) { pick(p) }
            }
        } label: {
            Text("People")
        }
        .menuStyle(.button).menuIndicator(.visible).fixedSize()
        .disabled(people.isEmpty)
        .help(people.isEmpty ? "Everyone saved in People is already ticked" : "Choose someone saved in People")
    }

    /// Saved people whose names match what is typed, best first. Someone
    /// already in the list says so, and picking them ticks that row instead
    /// of adding a second one.
    @ViewBuilder private func typedMatches(_ q: RosterQuestion) -> some View {
        let found = RosterCandidate.typeAhead(newName, rows: q.rows, book: model.personas.book)
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(found, id: \.persona.id) { m in
                    Button { pick(m.persona) } label: {
                        HStack(spacing: Ros.space(.s2)) {
                            Image(systemName: m.state == .new ? "plus.circle" : "checkmark.circle")
                                .foregroundStyle(Color.ros(m.state == .new ? .accent : .muted))
                            Text(m.persona.name).rosText(.m)
                            if let role = m.persona.role { Text(role).rosText(.s, .muted) }
                            Spacer(minLength: 0)
                            if let note = Self.stateNote(m.state) { Text(note).rosText(.xs, .muted) }
                        }
                        .padding(.vertical, Ros.space(.s1)).padding(.horizontal, Ros.space(.s2))
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(m.state == .new ? "Add \(m.persona.name)" : "Tick \(m.persona.name)")
                    .accessibilityLabel(Self.stateNote(m.state).map { "\(m.persona.name), \($0)" } ?? "Add \(m.persona.name)")
                }
            }
            .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small)
                .stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
            .padding(.top, Ros.space(.s1))
        }
    }

    private static func stateNote(_ s: RosterCandidate.TypeAheadMatch.State) -> String? {
        switch s {
        case .new: return nil
        case .listed: return "Already listed"
        case .ticked: return "Already listed · ticked"
        }
    }

    /// Rows that the typed text points at, to highlight in the list.
    private func highlighted(_ q: RosterQuestion) -> Set<String> {
        Set(RosterCandidate.typeAhead(newName, rows: q.rows, book: model.personas.book)
            .filter { $0.state != .new }.map(\.persona.id))
    }

    private func pick(_ p: Persona) {
        guard var q = model.rosterQuestion else { return }
        q.rows = RosterCandidate.adding(p.name, to: q.rows, book: model.personas.book)
        q.problem = nil
        newName = ""
        model.rosterQuestion = q
    }

    private func rowView(_ row: RosterCandidate, at i: Int) -> some View {
        Toggle(isOn: Binding(get: { row.isTicked }, set: { v in setTick(i, v) })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.role.map { "\(row.name) · \($0)" } ?? row.name).rosText(.m)
                if let note = model.rosterNote(row.source) { Text(note).rosText(.s, .muted) }
            }
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, Ros.space(.s1))
    }

    private func count(_ q: RosterQuestion) -> String {
        let n = q.rows.filter(\.isTicked).count
        return n == 1 ? "1 person" : "\(n) people"
    }

    private func setTick(_ i: Int, _ on: Bool) {
        guard var q = model.rosterQuestion, q.rows.indices.contains(i) else { return }
        q.rows[i].isTicked = on
        q.problem = nil
        model.rosterQuestion = q
    }

    private func addName() {
        guard var q = model.rosterQuestion else { return }
        q.rows = RosterCandidate.adding(newName, to: q.rows, book: model.personas.book)
        q.problem = nil
        newName = ""
        model.rosterQuestion = q
    }
}
