import XCTest
import EventKit
import DingCore
@testable import Ding

final class CalendarInviteeMappingTests: XCTestCase {
    private func makeEvent() -> EKEvent {
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = "Standup"
        event.startDate = start
        event.endDate = start.addingTimeInterval(1800)
        return event
    }

    func testEventWithoutAttendeesHasNoInvitees() throws {
        let event = makeEvent()
        XCTAssertEqual(CalendarStore.rawInvitees(of: event), [])
        XCTAssertEqual(try XCTUnwrap(CalendarStore.map(event)).invitees, .empty)
    }

    func testResponseMapping() {
        let expected: [(EKParticipantStatus, InviteeResponse)] = [
            (.accepted, .accepted), (.completed, .accepted), (.inProcess, .accepted),
            (.declined, .declined), (.tentative, .tentative), (.pending, .pending),
            (.delegated, .unknown), (.unknown, .unknown),
        ]
        for (status, response) in expected {
            XCTAssertEqual(CalendarStore.inviteeResponse(for: status), response)
        }
    }

    func testPersonMapping() {
        XCTAssertTrue(CalendarStore.isPerson(.person))
        XCTAssertTrue(CalendarStore.isPerson(.unknown))
        XCTAssertFalse(CalendarStore.isPerson(.room))
        XCTAssertFalse(CalendarStore.isPerson(.resource))
        XCTAssertFalse(CalendarStore.isPerson(.group))
    }
}
