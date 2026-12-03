import Foundation
import Testing
@testable import MatuCore

/// Tests for the "Models and meeting.json" block.
@Suite("Models")
struct ModelsTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_796_000_000)

    private func sampleMeeting() -> Meeting {
        Meeting(
            id: "2026-11-30_140000_abcd",
            title: "Advisor sync",
            createdAt: fixedDate,
            duration: 2880,
            mode: .call,
            status: .ready,
            errorMessage: nil,
            summaryModel: "test-model",
            tags: ["advisor"]
        )
    }

    @Test("Meeting survives a JSON round-trip unchanged")
    func meetingRoundTrip() throws {
        let original = sampleMeeting()
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Meeting.self, from: data)
        #expect(decoded == original)
    }

    @Test("Template, attendees and calendar event survive a round-trip")
    func meetingOptionalFieldsRoundTrip() throws {
        var original = sampleMeeting()
        original.templateID = "one-to-one"
        original.attendees = ["Sam"]
        original.calendarEventID = "EVT-1"
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(Meeting.self, from: data) == original)
    }

    @Test("A meeting.json written before template and attendees existed still loads, with them nil")
    func meetingWithoutOptionalFieldsLoads() throws {
        let old = """
        {"id":"2026-11-30_140000_abcd","title":"Old","createdAt":0,"duration":1,
         "mode":"call","status":"ready","tags":[]}
        """
        let m = try JSONDecoder().decode(Meeting.self, from: Data(old.utf8))
        #expect(m.templateID == nil && m.attendees == nil && m.calendarEventID == nil)
    }

    @Test("Unset optional fields are not written, so older files keep their bytes")
    func unsetOptionalFieldsAreOmitted() throws {
        let text = String(decoding: try JSONEncoder().encode(sampleMeeting()), as: UTF8.self)
        #expect(!text.contains("templateID") && !text.contains("attendees") && !text.contains("calendarEventID"))
    }

    @Test("Encoding the same meeting twice gives identical bytes")
    func encodingIsDeterministic() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let a = try encoder.encode(sampleMeeting())
        let b = try encoder.encode(sampleMeeting())
        #expect(a == b)
    }

    @Test("Meeting ID is yyyy-MM-dd_HHmmss_xxxx")
    func idFormat() throws {
        let id = Meeting.makeID(date: fixedDate)
        let pattern = #/^\d{4}-\d{2}-\d{2}_\d{6}_[0-9a-f]{4}$/#
        #expect(id.wholeMatch(of: pattern) != nil, "got \(id)")
    }

    @Test("IDs sort in time order, across minute, day, month and year boundaries")
    func idsSortByTime() {
        // 31 Dec 2025 23:59 → 1 Jan 2026 00:01 in local time: a day-first or
        // month-first format would sort these the wrong way round.
        let c = DateComponents(year: 2025, month: 12, day: 31, hour: 23, minute: 59)
        let calendar = Calendar.current
        let dates = [0.0, 120, 86_400 * 5, 86_400 * 40].map {
            calendar.date(from: c)!.addingTimeInterval($0)
        }
        let ids = dates.map { Meeting.makeID(date: $0) }
        #expect(ids == ids.sorted(), "got \(ids)")
    }

    @Test("IDs made at the same instant share a time prefix and differ in suffix")
    func idsAreUnique() {
        let ids = (0..<20).map { _ in Meeting.makeID(date: fixedDate) }
        #expect(Set(ids.map { $0.dropLast(5) }).count == 1)
        #expect(Set(ids).count > 1)
    }

    @Test("Speaker labels", arguments: [
        (Speaker.me, "Me"), (.others, "Others"), (.room, "Room"),
    ])
    func speakerLabels(speaker: Speaker, label: String) {
        #expect(speaker.label == label)
    }

    @Test("Default title names calls as calls")
    func defaultTitle() {
        #expect(Meeting.defaultTitle(for: fixedDate, mode: .call).hasPrefix("Call"))
        #expect(Meeting.defaultTitle(for: fixedDate, mode: .inPerson).hasPrefix("Meeting"))
    }

    @Test("Guard: meeting.json with an unknown status fails to decode")
    func unknownStatusFailsToDecode() throws {
        var object = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(sampleMeeting())) as! [String: Any]
        object["status"] = "exploded"
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Meeting.self, from: data)
        }
    }
}
