import Foundation
import Testing
@testable import MatuCore

/// Unit tests for `MeetingLinkExtractor`.
@Suite("MeetingLinkExtractor")
struct MeetingLinkExtractorTests {
    @Test("A Zoom link in the location is found")
    func zoomInLocation() {
        let url = MeetingLinkExtractor.meetingURL(
            eventURL: nil, location: "https://us02web.zoom.us/j/123456789?pwd=abc", notes: nil)
        #expect(url == URL(string: "https://us02web.zoom.us/j/123456789?pwd=abc"))
    }

    @Test("Google Meet and Teams links in notes are found")
    func meetAndTeamsInNotes() {
        let meet = MeetingLinkExtractor.meetingURL(
            eventURL: nil, location: nil,
            notes: "Join with Google Meet: https://meet.google.com/abc-defg-hij\nOr dial +1 555")
        #expect(meet == URL(string: "https://meet.google.com/abc-defg-hij"))

        let teamsLink = "https://teams.microsoft.com/l/meetup-join/19%3ameeting_X%40thread.v2/0?context=%7b%22Tid%22%7d"
        let teams = MeetingLinkExtractor.meetingURL(
            eventURL: nil, location: "Microsoft Teams Meeting",
            notes: "Join the meeting now <\(teamsLink)>\nMeeting options <https://teams.microsoft.com/meetingOptions/?x=1>")
        #expect(teams == URL(string: teamsLink))
    }

    @Test("A conferencing event URL wins over links in the text")
    func eventURLFirst() {
        let url = MeetingLinkExtractor.meetingURL(
            eventURL: URL(string: "https://zoom.us/j/111"),
            location: "https://meet.google.com/aaa-bbbb-ccc", notes: "https://zoom.us/j/222")
        #expect(url == URL(string: "https://zoom.us/j/111"))
    }

    @Test("Location is searched before notes")
    func locationBeforeNotes() {
        let url = MeetingLinkExtractor.meetingURL(
            eventURL: nil, location: "https://zoom.us/j/333", notes: "https://meet.google.com/aaa-bbbb-ccc")
        #expect(url == URL(string: "https://zoom.us/j/333"))
    }

    @Test("A non-conferencing event URL is not a meeting link")
    func eventURLNotConferencing() {
        let url = MeetingLinkExtractor.meetingURL(
            eventURL: URL(string: "https://docs.example.com/agenda"),
            location: nil, notes: "Agenda: https://docs.example.com/agenda")
        #expect(url == nil)
    }

    @Test("The earliest link in a text wins and trailing punctuation is dropped")
    func earliestLinkTrailingPunctuation() {
        let url = MeetingLinkExtractor.firstMeetingLink(
            in: "See the doc https://example.com/doc. Join (https://zoom.us/j/444). Backup https://meet.google.com/x-y-z.")
        #expect(url == URL(string: "https://zoom.us/j/444"))
    }

    @Test("Look-alike hosts, homepages and help links are rejected",
          arguments: [
              "https://zoom.us.evil.example/j/1",
              "https://notzoom.us/j/1",
              "https://zoom.us/",
              "https://zoom.us/u/abcdef",
              "https://meet.google.com/",
              "https://teams.microsoft.com/meetingOptions/?x=1",
              "https://aka.ms/JoinTeamsMeeting",
              "ftp://zoom.us/j/1",
              "zoom.us/j/1",
          ])
    func rejected(_ text: String) {
        #expect(MeetingLinkExtractor.firstMeetingLink(in: text) == nil)
    }

    @Test("Recognised join links on every supported service",
          arguments: [
              "https://zoom.us/j/1",
              "https://company.zoom.us/my/alex",
              "https://acme.zoomgov.com/j/9",
              "https://meet.google.com/abc-defg-hij",
              "https://teams.live.com/meet/9876?p=xyz",
              "HTTPS://ZOOM.US/j/5",
          ])
    func recognised(_ link: String) {
        #expect(MeetingLinkExtractor.firstMeetingLink(in: "Join: \(link)") == URL(string: link))
    }

    @Test("Empty and missing fields give no link")
    func emptyFields() {
        #expect(MeetingLinkExtractor.meetingURL(eventURL: nil, location: nil, notes: nil) == nil)
        #expect(MeetingLinkExtractor.meetingURL(eventURL: nil, location: "", notes: "  ") == nil)
    }

    @Test("Determinism: the same notes give the same link on every run")
    func deterministic() {
        let notes = "a https://zoom.us/j/1 b https://meet.google.com/q-r-s"
        let runs = (0..<5).map { _ in MeetingLinkExtractor.firstMeetingLink(in: notes)?.absoluteString }
        #expect(Set(runs).count == 1)
        #expect(runs.first == "https://zoom.us/j/1")
    }
}
