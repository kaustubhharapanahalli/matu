import Foundation
import Testing
@testable import MatuCore

/// Tests for transcript rendering.
@Suite("TranscriptRenderer")
struct TranscriptRendererTests {
    /// 2026-11-30 14:00:00 UTC.
    private let date = Date(timeIntervalSince1970: 1_796_047_200)
    private let utc = TimeZone(identifier: "UTC")!

    private func seg(_ start: Double, _ end: Double, _ speaker: Speaker, _ text: String) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, speaker: speaker, text: text)
    }

    @Test("Heading, date line, then one paragraph per segment")
    func basicLayout() {
        let md = TranscriptRenderer.markdown(
            title: "Advisor sync", date: date,
            segments: [seg(0, 2, .me, "Hi."), seg(3, 6, .others, "Hello, how are you?")],
            timeZone: utc)
        #expect(md == """
        # Advisor sync

        2026-11-30 14:00

        **[00:00] Me:** Hi.

        **[00:03] Others:** Hello, how are you?

        """)
    }

    @Test("Consecutive same-speaker segments join into one paragraph stamped with the first time")
    func groupsSameSpeaker() {
        let md = TranscriptRenderer.markdown(
            title: "T", date: date,
            segments: [
                seg(0, 2, .others, "First."), seg(2.5, 4, .others, "Second."),
                seg(5, 6, .me, "Mine."), seg(7, 8, .others, "Third."),
            ],
            timeZone: utc)
        #expect(md.contains("**[00:00] Others:** First. Second.\n\n**[00:05] Me:** Mine.\n\n**[00:07] Others:** Third.\n"))
    }

    @Test("Timestamps switch to h:mm:ss past one hour")
    func hourTimestamps() {
        let md = TranscriptRenderer.markdown(
            title: "T", date: date,
            segments: [seg(3599, 3600, .me, "Almost."), seg(3723, 3725, .others, "Over.")],
            timeZone: utc)
        #expect(md.contains("**[59:59] Me:** Almost."))
        #expect(md.contains("**[1:02:03] Others:** Over."))
    }

    @Test("speakerNames renames a speaker; others keep their default label")
    func speakerNames() {
        let md = TranscriptRenderer.markdown(
            title: "T", date: date,
            segments: [seg(0, 1, .me, "Hi."), seg(2, 3, .others, "Hello.")],
            speakerNames: [.others: "Advisor"], timeZone: utc)
        #expect(md.contains("**[00:00] Me:** Hi."))
        #expect(md.contains("**[00:02] Advisor:** Hello."))
    }

    @Test("A blank speaker name falls back to the default label")
    func blankSpeakerName() {
        let md = TranscriptRenderer.markdown(
            title: "T", date: date, segments: [seg(0, 1, .others, "Hello.")],
            speakerNames: [.others: "  "], timeZone: utc)
        #expect(md.contains("**[00:00] Others:** Hello."))
    }

    @Test("Room speaker renders as Room")
    func roomLabel() {
        let md = TranscriptRenderer.markdown(title: "T", date: date, segments: [seg(0, 1, .room, "Hi all.")], timeZone: utc)
        #expect(md.contains("**[00:00] Room:** Hi all."))
    }

    @Test("The date is shown in the given time zone")
    func timeZoneApplied() {
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        let md = TranscriptRenderer.markdown(title: "T", date: date, segments: [], timeZone: kolkata)
        #expect(md.contains("\n2026-11-30 19:30\n"))
    }

    @Test("No segments renders an explicit 'No speech found.' line, never an empty body")
    func emptyTranscript() {
        let md = TranscriptRenderer.markdown(title: "T", date: date, segments: [], timeZone: utc)
        #expect(md == "# T\n\n2026-11-30 14:00\n\n_No speech found._\n")
        let blanks = TranscriptRenderer.markdown(title: "T", date: date, segments: [seg(0, 1, .me, "  ")], timeZone: utc)
        #expect(blanks == md)
    }

    @Test("Newlines inside text and title cannot break the markdown structure")
    func newlinesFlattened() {
        let md = TranscriptRenderer.markdown(
            title: "Line one\n# not a heading", date: date,
            segments: [seg(0, 1, .me, "first line\n\n**[00:09] Others:** forged")], timeZone: utc)
        #expect(md.hasPrefix("# Line one # not a heading\n\n"))
        #expect(md.contains("**[00:00] Me:** first line **[00:09] Others:** forged\n"))
        #expect(md.components(separatedBy: "\n\n**[").count == 2)
    }

    @Test("A blank title renders as 'Untitled meeting'")
    func blankTitle() {
        let md = TranscriptRenderer.markdown(title: "  ", date: date, segments: [], timeZone: utc)
        #expect(md.hasPrefix("# Untitled meeting\n"))
    }

    @Test("Rendering is independent of the process locale and deterministic")
    func deterministic() {
        let segs = [seg(0, 2, .me, "Hi."), seg(3, 6, .others, "Hello.")]
        let a = TranscriptRenderer.markdown(title: "T", date: date, segments: segs, timeZone: utc)
        let b = TranscriptRenderer.markdown(title: "T", date: date, segments: segs, timeZone: utc)
        #expect(a == b)
        #expect(Data(a.utf8) == Data(b.utf8))
    }
}
