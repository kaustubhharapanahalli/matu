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
    /// The meeting's player, shared with the transcript, so a voice's clip
    /// shows Stop while it plays and stops the page's own playback first.
    let player: AudioPlayback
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
        // The design's panel: a raised card with a line border, radius 8.
        .background(Color.ros(.raised), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ros(.line), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("People in this meeting")
    }

    // MARK: Folded

    private func foldedLine(_ people: [Persona], _ rows: [VoiceRow]) -> some View {
        let named = rows.filter { $0.tagged != nil }.count
        return HStack(alignment: .center, spacing: 10) {
            LineIconView(icon: .people).foregroundStyle(Color.ros(.muted)).accessibilityHidden(true)
            Text(people.isEmpty ? "Nobody marked as here" : ConsentMessage.joinNames(people.map(\.name)))
                .font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.text)).lineLimit(2)
            if named > 0 {
                Text("· \(named == 1 ? "1 voice" : "\(named) voices") named")
                    .font(Ros.font(points: 13.5)).foregroundStyle(Color.ros(.muted))
            }
            Spacer(minLength: 0)
            Button("Edit") { folded = false }
                .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                .help("Change who was here and whose voice is whose")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Open

    private func open(_ people: [Persona], _ rows: [VoiceRow]) -> some View {
        let busy = model.processingIDs.contains(meeting.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Ros.space(.s2)) {
                LineIconView(icon: .people).foregroundStyle(Color.ros(.muted)).accessibilityHidden(true)
                Text("People in this meeting").font(Ros.font(points: 13, semibold: true))
                    .foregroundStyle(Color.ros(.text)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Done") { folded = true }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                    .help("Fold this panel to one line")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.ros(.line)).frame(height: 1) }
            HStack(alignment: .center, spacing: 6) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(people, id: \.id) { p in chip(p) }
                    Button {
                        Task { await model.reaskWhoWasHere(meeting.id) }
                    } label: { Text(people.isEmpty ? "Who was here?" : "+ Add") }
                        .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                        .disabled(busy)
                        .help(busy ? "Available when processing finishes" : "Mark who was at this meeting")
                }
                Spacer(minLength: 0)
                Button { WindowRouter.shared.open("people") } label: {
                    HStack(spacing: 4) { Text("Edit in People"); LineIconView(icon: .ext, size: 12) }
                }
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                    .help("Open People to rename or merge someone")
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("VOICES ON THE CALL").font(Ros.font(points: 11, semibold: true))
                        .tracking(Theme.tracking * 11).foregroundStyle(Color.ros(.dim))
                        .accessibilityLabel("Voices on the call").accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8).padding(.bottom, 4)
                        .overlay(alignment: .top) { Rectangle().fill(Color.ros(.line)).frame(height: 1) }
                        .padding(.top, 8)
                    ForEach(rows) { voiceRow($0, people: people) }
                }
                .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
            } else if let notice = voicesOffNotice(people) {
                notice.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
            }
            HStack(spacing: 10) {
                Button("Fix single lines in the transcript →", action: openTranscript)
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .s))
                Spacer(minLength: 0)
                Text("Names update the summary at once. Nothing is transcribed again.").rosText(.xs, .muted)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .overlay(alignment: .top) { Rectangle().fill(Color.ros(.line)).frame(height: 1) }
            .padding(.top, 6)
        }
    }

    /// A person as the design's chip: a pill on the page colour, the role muted after the name.
    private func chip(_ p: Persona) -> some View {
        HStack(spacing: 6) {
            Text(p.name).font(Ros.font(.s)).foregroundStyle(Color.ros(.text))
            if let r = p.role, !r.isEmpty { Text(r).font(Ros.font(.xs)).foregroundStyle(Color.ros(.muted)) }
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .background(Color.ros(.page), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.ros(.edge), lineWidth: 1))
    }

    /// Several people on one track, and nothing to tell them apart.
    private func voicesOffNotice(_ people: [Persona]) -> AnyView? {
        let v = model.voiceRecognition
        let others = people.filter { $0.id != Persona.meID }.count
        guard v != .on, others >= 2, let setup = RosterPrompt.setupTitle(v) else { return nil }
        let track = meeting.mode == .inPerson ? "the microphone" : "the call track"
        return AnyView(VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text("\(others) people share \(track). Their lines all show as Others, because Recognise voices is off.")
                .rosText(.s, .needsInk).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Ros.space(.s2)) {
                Button(setup) { Task { await model.setUpVoiceRecognition() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.voiceModelsDownloading)
                    .help("Downloads the voice models only when you click, then turns on Recognise voices. Process the meeting again to split its voices.")
                if model.voiceModelsDownloading { ProgressView().controlSize(.small) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ros(.needsFill), in: RoundedRectangle(cornerRadius: 6)))
    }

    /// One voice in the design's grid: play 28, label 92, quote, name 150, state 70.
    private func voiceRow(_ r: VoiceRow, people: [Persona]) -> some View {
        let shown = r.tagged ?? r.guess
        let clip = r.summary.clip(meetingID: meeting.id)
        let playing = player.playingClip == clip
        return HStack(alignment: .center, spacing: 8) {
            Button {
                if playing { player.pause() } else { player.play(clip, store: model.store) }
            } label: {
                Group {
                    if playing {
                        RoundedRectangle(cornerRadius: 1).frame(width: 8, height: 8)
                    } else {
                        LineIconView(icon: .play, size: 10)
                    }
                }
                .foregroundStyle(Color.ros(.muted))
                .frame(width: 26, height: 26)
                .background(Color.ros(.page), in: Circle())
                .overlay(Circle().strokeBorder(Color.ros(.edge), lineWidth: 1))
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(width: 28, alignment: .leading)
            .help(playing ? "Stop" : "Play a sample of \(r.summary.label)")
            .accessibilityLabel(playing ? "Stop \(r.summary.label)" : "Play \(r.summary.label)")
            Text("\(r.summary.label) · \(Self.speakingTime(r.summary.seconds))").font(Ros.font(.s))
                .foregroundStyle(Color.ros(.text)).lineLimit(1)
                .frame(width: 92, alignment: .leading)
            Text("\u{201C}\(r.summary.sample)\u{201D}").font(Ros.font(.s)).foregroundStyle(Color.ros(.muted))
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(r.summary.sample)
            namePicker(r, shown: shown, people: people).frame(width: 150)
            Group {
                if r.tagged != nil {
                    HStack(spacing: 4) { LineIconView(icon: .check, size: 12); Text("Yours") }
                        .font(Ros.font(.xs)).foregroundStyle(Color.ros(.goodInk))
                        .help("You named this voice")
                } else if let g = r.guess {
                    Button("Accept") { model.tagVoice(r.summary.voice, as: g.id, meetingID: meeting.id) }
                        .buttonStyle(SmallSecondaryButtonStyle())
                        .help("Matu thinks this is \(g.name) from earlier voice samples")
                }
            }
            .frame(width: 70, alignment: .leading)
        }
        .padding(.vertical, 5)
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
            HStack(spacing: 4) {
                Text(shown.map { guessed ? "\($0.name)?" : $0.name } ?? "Who is this?")
                    .lineLimit(1)
                Spacer(minLength: 0)
                LineIconView(icon: .chev, size: 12)
            }
            .font(Ros.font(.s)).foregroundStyle(Color.ros(guessed ? .muted : .text))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.ros(.page), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.ros(.edge), style: StrokeStyle(lineWidth: 1, dash: guessed ? [3, 2] : [])))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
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
