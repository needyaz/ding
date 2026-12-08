import XCTest
import DingCore
import DingIPC
@testable import Ding

/// Recorded meetings reach an assistant only through the third switch, and only what the helper may see.
@MainActor
final class RecordedMeetingsAccessTests: IsolatedDefaultsTestCase {
    private var calendar: FakeCalendar!
    private var model: AppModel!

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            calendar = FakeCalendar()
            let record = MeetingRecord(
                id: "m1", eventID: "secret-event", title: "Planning", start: Date(timeIntervalSince1970: 1_800_000_000),
                end: Date(timeIntervalSince1970: 1_800_001_800), invitees: [Invitee(name: "Ann", email: "ann@example.com")],
                calendarTitle: "Work", service: "Zoom",
                lines: [TranscriptLine(startMs: 0, endMs: 2000, track: .me, text: "hello", prints: [VoicePrint(values: [0.5])])],
                isFinal: true)
            let meeting = RecordedMeeting(record: record, speakers: [.voice(id: "me", isMe: true)])
            model = AppModel.test(calendar: calendar, recordedMeetings: { [meeting] })
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            model = nil
            calendar = nil
        }
        super.tearDown()
    }

    private func ask(_ method: String, _ params: [String: JSONValue] = [:]) -> ControlResponse {
        model.makeControlService().handle(ControlRequest(method: method, params: params))
    }

    func testOffByDefaultEvenWithTheOtherSwitchesOn() {
        suite.set(true, forKey: Pref.controlReadSchedule)
        suite.set(true, forKey: Pref.controlOpenMeetings)
        XCTAssertEqual(ask("list_recorded_meetings").error?.code, "recordings_access_off")
        XCTAssertEqual(ask("get_recorded_meeting", ["id": .string("m1")]).error?.code, "recordings_access_off")
    }

    func testOnWorksWithoutTheScheduleSwitchOrCalendarAccess() throws {
        suite.set(true, forKey: Pref.controlReadRecordings)
        calendar.access = .denied
        model.reload()
        let list = ask("list_recorded_meetings")
        XCTAssertEqual(list.result?.objectValue?["truncated"], .bool(false))
        let detail = try XCTUnwrap(ask("get_recorded_meeting", ["id": .string("m1")]).result?.objectValue)
        XCTAssertEqual(detail["invitees"], .array([.object(["name": .string("Ann"), "email": .string("ann@example.com"),
                                                           "response": .string("unknown"), "organizer": .bool(false)])]))
        XCTAssertEqual(ask("get_recorded_meeting", ["id": .string("nope")]).error?.code, "recording_not_found")
        XCTAssertEqual(ask("list_recorded_meetings", ["limit": .string("ten")]).error?.code, "invalid_argument")
        XCTAssertEqual(ask("list_recorded_meetings", ["from": .string("2100-01-01")]).result?.objectValue?["meetings"], .array([]))
    }

    func testTurningTheSwitchOffTakesEffectAtOnce() {
        let service = model.makeControlService()
        suite.set(true, forKey: Pref.controlReadRecordings)
        XCTAssertTrue(service.handle(ControlRequest(method: "list_recorded_meetings")).ok)
        suite.set(false, forKey: Pref.controlReadRecordings)
        XCTAssertEqual(service.handle(ControlRequest(method: "list_recorded_meetings")).error?.code, "recordings_access_off")
    }

    func testRepliesNeverCarryPrivateFields() throws {
        suite.set(true, forKey: Pref.controlReadRecordings)
        for response in [ask("list_recorded_meetings"), ask("get_recorded_meeting", ["id": .string("m1")])] {
            let json = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
            XCTAssertFalse(json.contains("secret-event"))
            XCTAssertFalse(json.contains("prints"))
        }
    }

    func testTheSwitchIsOffByDefaultAndFeedsPermissions() {
        XCTAssertFalse(Pref.controlPermissions.canReadRecordings)
        suite.set(true, forKey: Pref.controlReadRecordings)
        XCTAssertTrue(Pref.controlPermissions.canReadRecordings)
        XCTAssertEqual(SettingsTab.aiAccess.title, "AI Access")
    }
}
