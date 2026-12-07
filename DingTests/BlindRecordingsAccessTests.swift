import DingCore
import DingIPC
import XCTest
@testable import Ding

@MainActor
final class BlindRecordingsAccessTests: IsolatedDefaultsTestCase {
    private let secretEventID = "EVENT-SECRET-ID-777"
    private let printMarker = "0.123456"

    private func day(_ d: Int, hour: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: d, hour: hour))!
    }

    private func stored(_ id: String, day d: Int, final: Bool = true) -> RecordedMeeting {
        let start = day(d)
        let lines = [
            TranscriptLine(startMs: 1_000, endMs: 4_000, track: .me, text: "Hello from me"),
            TranscriptLine(startMs: 5_000, endMs: 9_000, track: .them, text: "Reply \"quoted\"", speakerNumber: 2,
                           prints: [VoicePrint(values: [0.123456, 0.654321])], speakerID: "2"),
        ]
        let record = MeetingRecord(
            id: id, eventID: secretEventID, title: "Meeting \(id)", start: start, end: start.addingTimeInterval(1800),
            invitees: [Invitee(name: "Riley Invitee", email: "riley@example.com", isOrganizer: true, response: .accepted)],
            calendarTitle: "Work", service: "Zoom", lines: lines, isFinal: final)
        return RecordedMeeting(record: record, speakers: [
            .voice(id: "me", isMe: true), .voice(id: "2", name: "Sam", isUserSet: true),
        ])
    }

    private var meetings: [RecordedMeeting] {
        [stored("a", day: 10), stored("b", day: 11), stored("c", day: 12), stored("live", day: 13, final: false)]
    }

    private func service(access: CalendarAccess = .granted) -> ControlService {
        let calendar = FakeCalendar()
        calendar.access = access
        let list = meetings
        return AppModel.test(calendar: calendar, recordedMeetings: { list }).makeControlService()
    }

    private func call(_ service: ControlService, _ method: String, _ params: [String: JSONValue] = [:]) -> ControlResponse {
        service.handle(ControlRequest(method: method, params: params))
    }

    private func text(_ response: ControlResponse) -> String {
        let data = (try? JSONEncoder().encode(response)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func object(_ response: ControlResponse) -> [String: Any] {
        guard let result = response.result, let data = try? JSONEncoder().encode(result),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private func ids(_ response: ControlResponse) -> [String] {
        ((object(response)["meetings"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
    }

    func testSwitchOffRefusesBothToolsEvenWithTheOtherSwitchesOn() {
        suite.set(true, forKey: Pref.controlReadSchedule)
        suite.set(true, forKey: Pref.controlOpenMeetings)
        let service = service()
        let cases: [(String, [String: JSONValue])] = [("list_recorded_meetings", [:]), ("get_recorded_meeting", ["id": .string("a")])]
        for (method, params) in cases {
            let response = call(service, method, params)
            XCTAssertFalse(response.ok, "\(method) should be refused while the recordings switch is off")
            XCTAssertEqual(response.error?.code, "recordings_access_off", "\(method) should say access is off, got \(text(response))")
            XCTAssertFalse(text(response).contains("Meeting a"), "a refused request must reveal no meeting")
        }
    }

    func testSwitchOnListsMeetingsWithoutScheduleSwitchOrCalendarAccess() {
        suite.set(true, forKey: Pref.controlReadRecordings)
        let service = service(access: .denied)
        let list = call(service, "list_recorded_meetings")
        XCTAssertTrue(list.ok, "listing should work with the switch on and calendar access denied, got \(text(list))")
        XCTAssertEqual(ids(list), ["c", "b", "a"], "finished meetings newest first, the one still recording left out")
        let one = call(service, "get_recorded_meeting", ["id": .string("a")])
        XCTAssertTrue(one.ok, "reading one should work with calendar access denied, got \(text(one))")
    }

    func testScheduleToolsStillWorkAndShowNoInviteesWithRecordingsOff() {
        suite.set(true, forKey: Pref.controlReadSchedule)
        let service = service()
        let next = call(service, "get_next_meeting")
        let all = call(service, "list_meetings")
        XCTAssertTrue(next.ok && all.ok, "schedule tools should still work")
        for response in [next, all] {
            XCTAssertFalse(text(response).contains("riley@example.com"), "schedule replies must carry no invitee email")
            XCTAssertFalse(text(response).contains("Riley Invitee"), "schedule replies must carry no invitee name")
        }
        XCTAssertEqual(call(service, "list_recorded_meetings").error?.code, "recordings_access_off")
    }

    func testTurningTheSwitchOffTakesEffectOnTheNextRequest() {
        suite.set(true, forKey: Pref.controlReadRecordings)
        let service = service()
        XCTAssertTrue(call(service, "list_recorded_meetings").ok, "first request, switch on, should succeed")
        suite.set(false, forKey: Pref.controlReadRecordings)
        XCTAssertEqual(call(service, "list_recorded_meetings").error?.code, "recordings_access_off",
                       "second request after turning the switch off should be refused")
    }

    func testGetRecordedMeetingReturnsInviteesSpeakersAndEveryLine() {
        suite.set(true, forKey: Pref.controlReadRecordings)
        let response = call(service(), "get_recorded_meeting", ["id": .string("a")])
        XCTAssertTrue(response.ok, "expected the meeting, got \(text(response))")
        let detail = object(response)
        XCTAssertEqual(detail["id"] as? String, "a")
        let invitees = detail["invitees"] as? [[String: Any]] ?? []
        XCTAssertEqual(invitees.first?["email"] as? String, "riley@example.com", "the invitee should be returned")
        XCTAssertEqual(invitees.first?["response"] as? String, "accepted")
        let speakers = detail["speakers"] as? [[String: Any]] ?? []
        XCTAssertEqual(speakers.compactMap { $0["label"] as? String }, ["You", "Sam"])
        XCTAssertEqual(speakers.compactMap { $0["status"] as? String }, ["you", "confirmed"])
        let lines = detail["transcript"] as? [[String: Any]] ?? []
        XCTAssertEqual(lines.count, 2, "every transcript line should be returned")
        XCTAssertEqual(lines.first?["text"] as? String, "Hello from me")
        XCTAssertEqual(lines.last?["speaker"] as? String, "Sam")
        XCTAssertEqual(lines.last?["start_seconds"] as? Int, 5)
    }

    func testUnknownAndUnfinishedIdsAreNotFound() {
        suite.set(true, forKey: Pref.controlReadRecordings)
        let service = service()
        XCTAssertEqual(call(service, "get_recorded_meeting", ["id": .string("nope")]).error?.code, "recording_not_found")
        XCTAssertEqual(call(service, "get_recorded_meeting", ["id": .string("live")]).error?.code, "recording_not_found",
                       "a meeting still being recorded cannot be read")
    }

    func testFromToAndLimitAreHonouredAndBadLimitIsInvalid() {
        suite.set(true, forKey: Pref.controlReadRecordings)
        let service = service()
        XCTAssertEqual(ids(call(service, "list_recorded_meetings", ["from": .string("2026-03-11"), "to": .string("2026-03-11")])), ["b"])
        XCTAssertEqual(ids(call(service, "list_recorded_meetings", ["from": .string("2026-03-11")])), ["c", "b"])
        XCTAssertEqual(ids(call(service, "list_recorded_meetings", ["to": .string("2026-03-10")])), ["a"])
        let limited = call(service, "list_recorded_meetings", ["limit": .int(1)])
        XCTAssertEqual(ids(limited), ["c"])
        XCTAssertEqual(object(limited)["truncated"] as? Bool, true, "more met the filter than were returned")
        XCTAssertEqual(call(service, "list_recorded_meetings", ["limit": .string("ten")]).error?.code, "invalid_argument")
    }

    func testNoReplyContainsVoicePrintsEventIdsOrPaths() {
        suite.set(true, forKey: Pref.controlReadRecordings)
        let service = service()
        let replies = [call(service, "list_recorded_meetings"), call(service, "get_recorded_meeting", ["id": .string("a")])]
        for response in replies {
            XCTAssertTrue(response.ok, "both tools should succeed here, got \(text(response))")
            let body = text(response)
            XCTAssertFalse(body.contains(printMarker), "a voice print leaked: \(body)")
            XCTAssertFalse(body.contains(secretEventID), "the event id leaked: \(body)")
            XCTAssertFalse(body.contains("/var/") || body.contains("/Users/") || body.contains(".wav") || body.contains(".m4a"),
                           "a path or audio file name leaked: \(body)")
        }
    }
}
