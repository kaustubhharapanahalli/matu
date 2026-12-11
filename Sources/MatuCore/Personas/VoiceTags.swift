import Foundation

// Tagging a whole voice at once.

/// Who a voice's lines are tagged with.
public enum VoiceTag: Hashable, Sendable {
    /// No line of the voice is tagged.
    case none
    /// Every line of the voice is tagged with this persona.
    case person(String)
    /// The lines carry different personas, or only some are tagged.
    case several
}

/// One voice of a meeting, as Who spoke lists it: enough to recognise the
/// voice by ear and by what it said, and who it is tagged as now.
public struct VoiceSummary: Hashable, Sendable {
    /// The voice.
    public let voice: VoiceKey
    /// "Voice N", as in the transcript.
    public let label: String
    /// The voice's lines, in order.
    public let lines: [Int]
    /// The summed length of those lines, in seconds.
    public let seconds: Double
    /// The voice's longest line, trimmed; the earliest wins a tie. A long line
    /// says the most about who is speaking.
    public let sample: String
    /// The start of the sample line, in seconds.
    public let sampleStart: Double
    /// The end of the sample line, in seconds.
    public let sampleEnd: Double
    /// Who the lines are tagged as now.
    public let tag: VoiceTag

    /// The stretch to play when the voice's play button is pressed: the
    /// sample line on the voice's own track, at most ``VoiceClip/maxLength``.
    ///
    /// Why: playing from the sample line to the end of the meeting runs on
    /// into other people's lines, with no way to stop it from the row.
    /// - Parameter meetingID: The meeting whose audio is played.
    public func clip(meetingID: String) -> VoiceClip {
        let track: PlaybackTrack = switch voice.track {
        case .me: .me
        case .others: .others
        case .room: .both
        }
        let end = min(max(sampleEnd, sampleStart), sampleStart + VoiceClip.maxLength)
        return VoiceClip(meetingID: meetingID, start: sampleStart, end: end, track: track)
    }
}

extension LineVoices {
    /// One summary per voice, in label order.
    ///
    /// - Parameters:
    ///   - transcript: The transcript these voices were worked out for.
    ///   - assignments: The meeting's tags; only line tags count, since a
    ///     track tag says nothing about which voice is whose.
    /// - Returns: An empty array when the meeting has no voices.
    public func summaries(transcript: [TranscriptSegment],
                          assignments: SpeakerAssignments) -> [VoiceSummary] {
        keys.compactMap { key in
            let lines = self.lines(of: key).filter { transcript.indices.contains($0) }
            guard let label = label(of: key), let first = lines.first else { return nil }
            var best = first
            for i in lines.dropFirst() where Self.trimmed(transcript[i]).count > Self.trimmed(transcript[best]).count {
                best = i
            }
            let people = Set(lines.map { assignments.personaID(forLine: $0) })
            let tag: VoiceTag
            if people == [nil] {
                tag = .none
            } else if people.count == 1, let only = people.first, let id = only {
                tag = .person(id)
            } else {
                tag = .several
            }
            return VoiceSummary(voice: key, label: label, lines: lines,
                                seconds: lines.reduce(0) { $0 + max(0, transcript[$1].end - transcript[$1].start) },
                                sample: Self.trimmed(transcript[best]), sampleStart: transcript[best].start,
                                sampleEnd: transcript[best].end,
                                tag: tag)
        }
    }

    private static func trimmed(_ s: TranscriptSegment) -> String {
        s.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension SpeakerAssignments {
    /// Tags every line of one voice with a persona, or clears them. Lines of
    /// other voices, and track tags, are left alone. On save, a voice tagged
    /// this way is enrolled as a sample of that persona (`VoiceEnrolment`).
    ///
    /// - Parameters:
    ///   - voice: The voice.
    ///   - personaID: The persona; `nil` removes the voice's line tags.
    ///   - lineVoices: The meeting's voices, worked out for `transcript`.
    ///   - transcript: The meeting's transcript.
    /// - Throws: ``PersonaError/lineOutOfRange(index:count:)`` when the voices
    ///   were worked out for a different transcript. Nothing is changed then.
    public mutating func assign(voice: VoiceKey, to personaID: String?, lineVoices: LineVoices,
                                in transcript: [TranscriptSegment]) throws {
        let lines = lineVoices.lines(of: voice)
        guard !lines.isEmpty else { return }
        try assign(lines: lines, to: personaID, in: transcript)
    }
}
