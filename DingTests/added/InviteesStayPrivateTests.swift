import XCTest
import DingCore
import DingIPC
@testable import Ding

/// Invitees are held inside the app; the control service never carries them.
@MainActor
final class InviteesStayPrivateTests: IsolatedDefaultsTestCase {
    func testControlServiceOmitsInvitees() throws {
        let calendar = FakeCalendar()
        let model = AppModel.test(calendar: calendar)
        suite.set(true, forKey: Pref.controlReadSchedule)
        suite.set(true, forKey: Pref.controlOpenMeetings)
        var event = DingEvent.test("a", startingIn: 3600)
        event.invitees = InviteeList(others: [Invitee(name: "Zed Test", email: "zed@test.example")])
        calendar.stubEvents = [event]
        model.reload()
        let service = model.makeControlService()

        let responses = [
            service.handle(ControlRequest(method: "get_next_meeting")),
            service.handle(ControlRequest(method: "list_meetings", params: ["days": .int(7)])),
        ]
        for response in responses {
            XCTAssertTrue(response.ok)
            let json = String(decoding: try JSONEncoder().encode(response.result), as: UTF8.self)
            XCTAssertTrue(json.contains(event.title), "the meeting itself is listed")
            XCTAssertFalse(json.contains("Zed Test"))
            XCTAssertFalse(json.contains("zed@test.example"))
            XCTAssertFalse(json.contains("invitees"))
        }
    }
}
