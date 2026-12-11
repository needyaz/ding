import XCTest
@testable import DingCore

/// What a stored meeting keeps, and how long it says it lasted.
final class MeetingRecordTests: DingCoreTestCase {
    private func record(lines: [TranscriptLine] = []) -> MeetingRecord {
        MeetingRecord(
            id: "e1", eventID: "e", title: "Standup", start: date(2026, 1, 1, 9), end: date(2026, 1, 1, 9, 30),
            invitees: [Invitee(name: "Riley", email: "riley@example.com", isOrganizer: true, response: .accepted)],
            calendarTitle: "Work", service: "Zoom", lines: lines, isFinal: true, speechNote: .unavailable)
    }

    func testRoundTrip() throws {
        let m = record(lines: [TranscriptLine(startMs: 1000, endMs: 2000, track: .them, text: "hi")])
        let back = try JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
    }

    func testStopReasonIsSavedAndNilByDefault() throws {
        var m = record()
        XCTAssertNil(m.stopReason)
        m.stopReason = .callEnded
        let back = try JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back.stopReason, .callEnded)
        XCTAssertEqual(try JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(record())).stopReason, nil)
    }

    func testALineKeepsTheSpeakerItWasGiven() throws {
        let line = TranscriptLine(startMs: 0, endMs: 1, track: .them, text: "hi", speakerNumber: 1, speakerID: "B")
        XCTAssertEqual(line.speakerID, "B")
        let data = try JSONEncoder().encode(record(lines: [line]))
        let back = try JSONDecoder().decode(MeetingRecord.self, from: data)
        XCTAssertEqual(back.lines.first?.speakerID, "B")
        XCTAssertNil(back.speakers)
        XCTAssertEqual(TranscriptLine(startMs: 0, endMs: 1, track: .them, text: "hi", speakerNumber: 2).speakerID, "2")
    }

    func testOlderFilesWithoutCalendarAndServiceStillLoad() throws {
        let data = try JSONEncoder().encode(record())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["calendarTitle"] = nil
        object["service"] = nil
        let back = try JSONDecoder().decode(MeetingRecord.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(back.calendarTitle)
        XCTAssertNil(back.service)
    }

    func testDuration() {
        XCTAssertEqual(record().durationSeconds, 1800)
        XCTAssertEqual(record(lines: [TranscriptLine(startMs: 0, endMs: 61_500, track: .me, text: "x")]).durationSeconds, 61)
        var backwards = record()
        backwards.end = date(2026, 1, 1, 8)
        XCTAssertEqual(backwards.durationSeconds, 0)
    }
}
