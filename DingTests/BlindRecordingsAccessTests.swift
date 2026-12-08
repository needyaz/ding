import DingCore
import DingIPC
import XCTest
@testable import Ding

@MainActor
final class BlindRecordingsAccessTests: IsolatedDefaultsTestCase {
    private var calendar: FakeCalendar!
    private var model: AppModel!
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func recorded(_ id: String, daysAgo: Int, final: Bool = true) -> RecordedMeeting {
        let start = base.addingTimeInterval(-Double(daysAgo) * 86_400)
        let lines = [
            TranscriptLine(startMs: 1_000, endMs: 4_500, track: .me, text: "Hello from me", speakerID: "me"),
            TranscriptLine(startMs: 5_000, endMs: 9_000, track: .them, text: "Reply \"quoted\"", speakerNumber: 1,
                           prints: [VoicePrint(values: [0.123456, 0.654321])], speakerID: "v1"),
        ]
        let record = MeetingRecord(
            id: id, eventID: "EVENT-SECRET-\(id)", title: "Title \(id)", start: start, end: start.addingTimeInterval(1_800),
            invitees: [Invitee(name: "Zed Test", email: "zed@test.example", isOrganizer: true, response: .accepted),
                       Invitee(name: "Quin Test", email: nil, response: .declined)],
            calendarTitle: "Work", service: "Zoom", lines: lines, isFinal: final)
        return RecordedMeeting(record: record, speakers: [
            .voice(id: "me", isMe: true),
            .voice(id: "v1", name: "Sam", number: 1, isUserSet: true),
        ])
    }

    private func makeModel(_ meetings: [RecordedMeeting]) {
        calendar = FakeCalendar()
        model = AppModel.test(calendar: calendar, recordedMeetings: { meetings })
    }

    private func call(_ method: String, _ params: [String: JSONValue] = [:]) -> ControlResponse {
        model.makeControlService().handle(ControlRequest(method: method, params: params))
    }

    private func text(_ response: ControlResponse) -> String {
        String(decoding: (try? JSONEncoder().encode(response.result)) ?? Data(), as: UTF8.self)
    }

    private func ids(_ response: ControlResponse) -> [String] {
        guard case .array(let items) = response.result?.objectValue?["meetings"] ?? .null else { return [] }
        return items.compactMap { $0.objectValue?["id"]?.stringValue }
    }

    override func tearDown() {
        MainActor.assumeIsolated { model = nil; calendar = nil }
        super.tearDown()
    }

    func testBothToolsAreRefusedWhileTheSwitchIsOff() {
        makeModel([recorded("a", daysAgo: 1)])
        suite.set(true, forKey: Pref.controlReadSchedule)
        suite.set(true, forKey: Pref.controlOpenMeetings)
        XCTAssertEqual(call("list_recorded_meetings").error?.code, "recordings_access_off",
                       "Expected list_recorded_meetings to say access is off by default")
        XCTAssertEqual(call("get_recorded_meeting", ["id": .string("a")]).error?.code, "recordings_access_off",
                       "Expected get_recorded_meeting to say access is off by default")
    }

    func testListingWorksWithTheScheduleSwitchOffAndNoCalendarAccess() {
        makeModel([recorded("a", daysAgo: 1), recorded("b", daysAgo: 2)])
        calendar.access = .denied
        model.reload()
        suite.set(true, forKey: Pref.controlReadRecordings)
        suite.set(false, forKey: Pref.controlReadSchedule)
        let list = call("list_recorded_meetings")
        XCTAssertTrue(list.ok, "Expected the list to work without schedule access or calendar access, got \(String(describing: list.error))")
        XCTAssertEqual(ids(list), ["a", "b"], "Expected newest first")
        XCTAssertTrue(call("get_recorded_meeting", ["id": .string("a")]).ok, "Expected get to work without calendar access")
    }

    func testTurningTheSwitchOffTakesEffectOnTheNextRequest() {
        makeModel([recorded("a", daysAgo: 1)])
        suite.set(true, forKey: Pref.controlReadRecordings)
        let service = model.makeControlService()
        XCTAssertTrue(service.handle(ControlRequest(method: "list_recorded_meetings")).ok, "Expected the first request to work")
        suite.set(false, forKey: Pref.controlReadRecordings)
        XCTAssertEqual(service.handle(ControlRequest(method: "list_recorded_meetings")).error?.code, "recordings_access_off",
                       "Expected the second request to be refused at once")
    }

    func testScheduleToolsStayPrivateWhileRecordingsAreOff() throws {
        makeModel([recorded("a", daysAgo: 1)])
        var event = DingEvent.test("m1", startingIn: 3600, from: Date())
        event.invitees = InviteeList(me: nil, others: [Invitee(name: "Zed Test", email: "zed@test.example")])
        calendar.stubEvents = [event]
        model.reload()
        suite.set(true, forKey: Pref.controlReadSchedule)
        for response in [call("get_next_meeting"), call("list_meetings", ["days": .int(7)])] {
            XCTAssertTrue(response.ok, "Expected the schedule tools to work")
            let out = text(response)
            XCTAssertTrue(out.contains("m1"), "Expected the meeting in \(out)")
            XCTAssertFalse(out.contains("Zed Test") || out.contains("zed@test.example"), "Expected no invitee in \(out)")
        }
    }

    func testGetReturnsInviteesSpeakersAndEveryLine() throws {
        makeModel([recorded("a", daysAgo: 1), recorded("live", daysAgo: 0, final: false)])
        suite.set(true, forKey: Pref.controlReadRecordings)
        let response = call("get_recorded_meeting", ["id": .string("a")])
        XCTAssertTrue(response.ok, "Expected the stored meeting to be returned")
        let out = text(response)
        for needle in ["Zed Test", "zed@test.example", "Quin Test", "declined", "Sam", "You", "Hello from me", "Reply \\\"quoted\\\""] {
            XCTAssertTrue(out.contains(needle), "Expected \(needle) in \(out)")
        }
        guard case .array(let lines) = response.result?.objectValue?["transcript"] ?? .null else {
            return XCTFail("Expected a transcript array in \(out)")
        }
        XCTAssertEqual(lines.count, 2, "Expected both transcript lines")
        XCTAssertEqual(call("get_recorded_meeting", ["id": .string("nope")]).error?.code, "recording_not_found",
                       "Expected an unknown id to be not found")
        XCTAssertEqual(call("get_recorded_meeting", ["id": .string("live")]).error?.code, "recording_not_found",
                       "Expected a meeting still recording to be not found")
        XCTAssertEqual(ids(call("list_recorded_meetings")), ["a"], "Expected the unfinished meeting to be left out")
    }

    func testFiltersAndLimitAreHonouredAndBadValuesRefused() {
        makeModel([recorded("a", daysAgo: 1), recorded("b", daysAgo: 2), recorded("c", daysAgo: 3)])
        suite.set(true, forKey: Pref.controlReadRecordings)
        XCTAssertEqual(ids(call("list_recorded_meetings", ["limit": .int(2)])), ["a", "b"], "Expected limit 2 to give the two newest")
        XCTAssertEqual(call("list_recorded_meetings", ["limit": .int(2)]).result?.objectValue?["truncated"], .bool(true),
                       "Expected truncated true")
        XCTAssertEqual(ids(call("list_recorded_meetings", ["from": .string("2001-01-01"), "to": .string("2001-01-02")])), [],
                       "Expected no meeting in a range long before them")
        XCTAssertEqual(ids(call("list_recorded_meetings", ["from": .string("2001-01-01")])).count, 3,
                       "Expected from alone to keep all three")
        XCTAssertEqual(ids(call("list_recorded_meetings", ["to": .string("2001-01-01")])), [], "Expected to alone to drop all")
        XCTAssertEqual(call("list_recorded_meetings", ["limit": .string("ten")]).error?.code, "invalid_argument",
                       "Expected a mistyped limit to be invalid_argument")
        XCTAssertEqual(call("list_recorded_meetings", ["from": .string("tomorrow")]).error?.code, "invalid_argument",
                       "Expected a non-date to be invalid_argument")
    }

    func testNoReplyHoldsVoicePrintsAudioNamesOrPaths() {
        makeModel([recorded("a", daysAgo: 1)])
        suite.set(true, forKey: Pref.controlReadRecordings)
        for response in [call("list_recorded_meetings"), call("get_recorded_meeting", ["id": .string("a")])] {
            let out = text(response)
            XCTAssertFalse(out.contains("0.123456") || out.contains("0.654321"), "Expected no voice print in \(out)")
            XCTAssertFalse(out.contains("EVENT-SECRET"), "Expected no event id in \(out)")
            XCTAssertFalse(out.contains(".m4a") || out.contains(".wav") || out.contains("/tmp") || out.contains("/Users"),
                           "Expected no audio or path in \(out)")
        }
    }
}
