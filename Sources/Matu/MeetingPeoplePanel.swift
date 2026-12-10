import AppKit
import MatuCore
import SwiftUI

// "People in this meeting": who was there and whose voice is whose, on the
// meeting page itself. Why: the design review found the names, the voices
// and the speaker fixes in three different places (a header line, a menu
// item and the Tag who spoke sheet). This panel puts the first two where
// the summary is read, and points at the transcript for the third.

extension AppModel {
    /// Tags every line of one voice and saves at once, as the voice rows of
    /// Tag who spoke do. Names in the summary follow without a new summary.
    /// - Returns: Whether the tag was saved.
    @discardableResult
    func tagVoice(_ voice: VoiceKey, as personaID: String?, meetingID: String) -> Bool {
        guard let segments = (try? store.loadTranscript(id: meetingID)) ?? nil else { return false }
        var a = (speakerAssignments(meetingID) ?? SpeakerAssignments()).droppingStaleLines(for: segments)
        let lv = LineVoices(transcript: segments, voices: meetingVoices(meetingID))
        do { try a.assign(voice: voice, to: personaID, lineVoices: lv, in: segments) } catch { show(error); return false }
        return saveAssignments(a, meetingID: meetingID)
    }

    /// Tags transcript lines and saves at once (the inline "Who said this?").
    /// - Returns: Whether the tag was saved.
    @discardableResult
    func tagLines(_ lines: [Int], as personaID: String?, meetingID: String) -> Bool {
        guard let segments = (try? store.loadTranscript(id: meetingID)) ?? nil else { return false }
        var a = (speakerAssignments(meetingID) ?? SpeakerAssignments()).droppingStaleLines(for: segments)
        do { try a.assign(lines: lines, to: personaID, in: segments) } catch { show(error); return false }
        return saveAssignments(a, meetingID: meetingID)
    }
}

extension AppModel {
    /// Lines whose name is Matu's guess from a voice sample rather than a
    /// tag, for the dotted underline in the transcript.
    func guessedLines(_ meeting: Meeting, segments: [TranscriptSegment]) -> Set<Int> {
        _ = personas.revision
        let tags = speakerAssignments(meeting.id)
        let guesses = RosterMatcher.lines(of: meeting, transcript: segments, voices: meetingVoices(meeting.id),
                                          book: personas.book)
        return Set(guesses.keys.filter { i in
            segments.indices.contains(i) && tags?.personaID(forLine: i) == nil
                && tags?.tracks[segments[i].speaker] == nil
        })
    }
}

/// One voice as the panel shows it.
private struct VoiceRow: Identifiable {
    let summary: VoiceSummary
    /// The confirmed person, from a saved tag.
    let tagged: Persona?
    /// The person Matu guesses from earlier voice samples, when not tagged.
    let guess: Persona?
    var id: String { summary.label }
}

/// The panel under a meeting's title.
struct MeetingPeoplePanel: View {
    let model: AppModel
    let meeting: Meeting
    /// Plays the meeting from a time, in seconds.
    let play: (Double) -> Void
    /// Opens the transcript, where single lines are fixed.
    let openTranscript: () -> Void
    @ViewState private var folded: Bool?

    var body: some View {
        let people = Roster.people(of: meeting, in: model.personas.book)
        let rows = voiceRows()
        let isFolded = folded ?? (!people.isEmpty && rows.allSatisfy { $0.tagged != nil })
        Group {
            if isFolded { foldedLine(people, rows) } else { open(people, rows) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("People in this meeting")
    }

    // MARK: Folded

    private func foldedLine(_ people: [Persona], _ rows: [VoiceRow]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Ros.space(.s2)) {
            Image(systemName: "person.2").foregroundStyle(Color.ros(.muted)).accessibilityHidden(true)
            Text(Self.summaryLine(people, named: rows.filter { $0.tagged != nil }.count))
                .rosText(.m).lineLimit(2)
            Button("Edit") { folded = false }
                .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
                .help("Change who was here and whose voice is whose")
        }
    }

    static func summaryLine(_ people: [Persona], named: Int) -> String {
        let names = people.isEmpty ? "Nobody marked as here" : ConsentMessage.joinNames(people.map(\.name))
        guard named > 0 else { return names }
        return "\(names) · \(named == 1 ? "1 voice" : "\(named) voices") named"
    }

    // MARK: Open

    private func open(_ people: [Persona], _ rows: [VoiceRow]) -> some View {
        let busy = model.processingIDs.contains(meeting.id)
        return VStack(alignment: .leading, spacing: Ros.space(.s3)) {
            HStack {
                Text("People in this meeting").rosText(.s, .muted, semibold: true)
                Spacer()
                Button("Done") { folded = true }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                    .help("Fold this panel to one line")
            }
            FlowLayout(spacing: Ros.space(.s2), lineSpacing: Ros.space(.s2)) {
                ForEach(people, id: \.id) { p in chip(p.name) }
                Button {
                    Task { await model.reaskWhoWasHere(meeting.id) }
                } label: { Label(people.isEmpty ? "Who was here?" : "Add", systemImage: "plus") }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                    .disabled(busy)
                    .help(busy ? "Available when processing finishes" : "Mark who was at this meeting")
                Button("Edit in People") { WindowRouter.shared.open("people") }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                    .help("Open People to rename or merge someone")
            }
            if !rows.isEmpty {
                Text("Voices on the call").rosText(.s, .muted, semibold: true).padding(.top, Ros.space(.s1))
                VStack(alignment: .leading, spacing: Ros.space(.s1)) {
                    ForEach(rows) { voiceRow($0, people: people) }
                }
            } else if let notice = voicesOffNotice(people) {
                notice
            }
            HStack(spacing: Ros.space(.s4)) {
                Button("Fix single lines in the transcript →", action: openTranscript)
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                Text("Names update the summary at once. Nothing is transcribed again.").rosText(.xs, .dim)
            }
        }
        .padding(Ros.space(.s4))
        .background(Color.ros(.panel), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium)
            .stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
    }

    private func chip(_ name: String) -> some View {
        Text(name).rosText(.s)
            .padding(.horizontal, Ros.space(.s2)).padding(.vertical, 3)
            .background(Color.ros(.raised), in: Capsule())
            .overlay(Capsule().stroke(Color.ros(.line), lineWidth: Theme.Stroke.hairline))
    }

    /// Several people on one track, and nothing to tell them apart.
    private func voicesOffNotice(_ people: [Persona]) -> AnyView? {
        let v = model.voiceRecognition
        let others = people.filter { $0.id != Persona.meID }.count
        guard v != .on, others >= 2, let setup = RosterPrompt.setupTitle(v) else { return nil }
        let track = meeting.mode == .inPerson ? "the microphone" : "the call track"
        return AnyView(VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text("\(others) people share \(track). Their lines all show as Others, because Recognise voices is off.")
                .rosText(.s, .muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Ros.space(.s2)) {
                Button(setup) { Task { await model.setUpVoiceRecognition() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.voiceModelsDownloading)
                    .help("Downloads the voice models only when you click, then turns on Recognise voices. Process the meeting again to split its voices.")
                if model.voiceModelsDownloading { ProgressView().controlSize(.small) }
            }
        }
        .padding(Ros.space(.s3))
        .overlay(alignment: .leading) { Rectangle().fill(Color.ros(.needsMark)).frame(width: 2) })
    }

    private func voiceRow(_ r: VoiceRow, people: [Persona]) -> some View {
        let shown = r.tagged ?? r.guess
        return HStack(alignment: .center, spacing: Ros.space(.s2)) {
            Button { play(r.summary.sampleStart) } label: { Image(systemName: "play.fill") }
                .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                .frame(width: 28, height: 28)
                .help("Play \(r.summary.label)")
                .accessibilityLabel("Play \(r.summary.label)")
            VStack(alignment: .leading, spacing: 1) {
                Text("\(r.summary.label) · \(Self.speakingTime(r.summary.seconds))").rosText(.s, .muted)
                Text("\u{201C}\(r.summary.sample)\u{201D}").rosText(.s).lineLimit(1).truncationMode(.tail)
                    .help(r.summary.sample)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            namePicker(r, shown: shown, people: people)
            if r.tagged != nil {
                Text("✓ Yours").rosText(.xs, .goodInk).help("You named this voice")
            } else if let g = r.guess {
                Button("Accept") { model.tagVoice(r.summary.voice, as: g.id, meetingID: meeting.id) }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                    .help("Matu thinks this is \(g.name) from earlier voice samples")
            }
        }
        .frame(minHeight: 28)
        .accessibilityElement(children: .contain)
    }

    private func namePicker(_ r: VoiceRow, shown: Persona?, people: [Persona]) -> some View {
        let c = SpeakerFix.choices(present: people.map(\.id), book: model.personas.book)
        let guessed = r.tagged == nil
        return Menu {
            ForEach(c.present, id: \.id) { p in
                Button(p.name) { model.tagVoice(r.summary.voice, as: p.id, meetingID: meeting.id) }
            }
            if !c.others.isEmpty {
                Divider()
                Menu("Others in People") {
                    ForEach(c.others, id: \.id) { p in
                        Button(p.name) { model.tagVoice(r.summary.voice, as: p.id, meetingID: meeting.id) }
                    }
                }
            }
            if r.tagged != nil {
                Divider()
                Button("Not identified") { model.tagVoice(r.summary.voice, as: nil, meetingID: meeting.id) }
            }
        } label: {
            Text(shown.map { guessed ? "\($0.name)?" : $0.name } ?? "Who is this?")
                .rosText(.s, shown == nil ? .muted : .text)
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .padding(.horizontal, Ros.space(.s2)).padding(.vertical, 2)
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small)
            .stroke(Color.ros(.line), style: StrokeStyle(lineWidth: 1, dash: guessed ? [3, 2] : [])))
        .help(guessed ? "A guess. Pick a name to confirm it." : "Who \(r.summary.label) is")
        .accessibilityLabel(shown.map { "\(r.summary.label): \($0.name)\(guessed ? ", guessed" : "")" }
            ?? "\(r.summary.label): not identified")
    }

    private static func speakingTime(_ seconds: Double) -> String {
        seconds >= 60 ? "\(Int((seconds / 60).rounded())) min" : "\(Int(seconds.rounded())) s"
    }

    // MARK: Data

    private func voiceRows() -> [VoiceRow] {
        _ = model.personas.revision
        guard let voices = model.meetingVoices(meeting.id),
              let segments = (try? model.store.loadTranscript(id: meeting.id)) ?? nil else { return [] }
        let book = model.personas.book
        let tags = (model.speakerAssignments(meeting.id) ?? SpeakerAssignments()).droppingStaleLines(for: segments)
        let lv = LineVoices(transcript: segments, voices: voices)
        let guesses = RosterMatcher.lines(of: meeting, transcript: segments, voices: voices, book: book)
        return lv.summaries(transcript: segments, assignments: tags).map { s in
            var tagged: Persona?
            if case .person(let id) = s.tag { tagged = book.persona(id) }
            return VoiceRow(summary: s, tagged: tagged, guess: tagged == nil ? s.lines.lazy.compactMap { guesses[$0] }.first : nil)
        }
    }
}
