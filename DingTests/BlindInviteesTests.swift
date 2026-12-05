import XCTest
import EventKit
import DingCore
import DingIPC
@testable import Ding

@MainActor
final class BlindInviteesTests: IsolatedDefaultsTestCase {
    private func person(_ name: String?, _ address: String?, me: Bool = false, organizer: Bool = false,
                        isPerson: Bool = true, response: InviteeResponse = .unknown) -> RawInvitee {
        RawInvitee(name: name, address: address, isCurrentUser: me, isOrganizer: organizer,
                   isPerson: isPerson, response: response)
    }

    func testEmailFromAddress() {
        XCTAssertEqual(InviteeReader.email(fromAddress: "mailto:Riley@Acme.com "), "riley@acme.com",
                       "Expected a mailto address to be trimmed and lower-cased")
        XCTAssertEqual(InviteeReader.email(fromAddress: "MAILTO:riley@acme.com"), "riley@acme.com",
                       "Expected an upper-case MAILTO prefix to be dropped")
        for bad in ["tel:+15551234567", "", "mailto:", nil] as [String?] {
            XCTAssertNil(InviteeReader.email(fromAddress: bad), "Expected no email for \(bad ?? "nil")")
        }
    }

    func testDisplayNames() {
        XCTAssertEqual(InviteeReader.displayName(name: "Okafor, Riley", email: nil), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: "riley.okafor@acme.com"), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: "riley.okafor@acme.com", email: "riley.okafor@acme.com"), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: "sam_lee-2@acme.com"), "Sam Lee")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: "42@acme.com"), "Unknown")
        XCTAssertEqual(InviteeReader.displayName(name: "  Riley   Okafor ", email: nil), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: "A, B, C", email: nil), "A, B, C",
                       "Expected a name with two commas to stay as it is")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: nil), "Unknown")
    }

    func testReadKeepsPeopleAndDropsRoomsAndGroups() throws {
        let list = InviteeReader.read([
            person("Me Myself", "mailto:me@acme.com", me: true),
            person("Ann", "mailto:ann@acme.com"),
            person("Room 4", "mailto:room4@acme.com", isPerson: false),
            person("Ben", "mailto:ben@acme.com"),
            person("All Staff", "mailto:staff@acme.com", isPerson: false),
        ])
        XCTAssertEqual(list.me?.email, "me@acme.com", "Expected the current user to be me")
        XCTAssertEqual(list.others.map { $0.email }, ["ann@acme.com", "ben@acme.com"],
                       "Expected the two people in order, without the room or the group")
    }

    func testReadMergesDuplicates() {
        let list = InviteeReader.read([
            person("A", "mailto:a@x.com", response: .unknown),
            person("A", "mailto:A@X.com", organizer: true, response: .accepted),
        ])
        XCTAssertEqual(list.others.count, 1, "Expected one invitee for the same email in two letter cases")
        XCTAssertEqual(list.others.first?.isOrganizer, true, "Expected organizer to be kept from any copy")
        XCTAssertEqual(list.others.first?.response, .accepted, "Expected the known response to be kept")

        let sameName = InviteeReader.read([person("Zoe", nil), person("ZOE", nil)])
        XCTAssertEqual(sameName.others.count, 1, "Expected one invitee for the same name without email")
        let twoNames = InviteeReader.read([person("Zoe", nil), person("Yan", nil)])
        XCTAssertEqual(twoNames.others.count, 2, "Expected two invitees for two different names without email")
    }

    func testReadDropsCurrentUserAliases() {
        let list = InviteeReader.read([
            person("Me", "mailto:me@acme.com", me: true),
            person("Me again", "mailto:alias@acme.com", me: true),
            person("Me", "mailto:ME@acme.com"),
            person("Ann", "mailto:ann@acme.com"),
        ])
        XCTAssertEqual(list.me?.email, "me@acme.com")
        XCTAssertEqual(list.others.map { $0.email }, ["ann@acme.com"],
                       "Expected the second current-user entry and the entry with my email to be dropped")
    }

    func testReadCapsOthersAtFifty() {
        let raw = (0..<53).map { person("P\($0)", "mailto:p\($0)@x.com") }
        let list = InviteeReader.read(raw)
        XCTAssertEqual(InviteeReader.maxOthers, 50)
        XCTAssertEqual(list.others.count, 50, "Expected 50 others")
        XCTAssertEqual(list.hiddenCount, 3, "Expected 3 hidden")
        XCTAssertEqual(list.others.first?.email, "p0@x.com")
        XCTAssertEqual(list.others.last?.email, "p49@x.com", "Expected input order to be kept")
    }

    func testCandidatesOrganizerAndEmpty() {
        let list = InviteeList(
            me: Invitee(name: "Me", email: "me@x.com", isOrganizer: true),
            others: [
                Invitee(name: "D", email: "d@x.com", response: .declined),
                Invitee(name: "T", email: "t@x.com", response: .tentative),
                Invitee(name: "P", email: "p@x.com", response: .pending),
                Invitee(name: "U", email: "u@x.com", response: .unknown),
            ])
        XCTAssertEqual(list.candidates.map { $0.name }, ["T", "P", "U"], "Expected candidates to leave out who declined")
        XCTAssertEqual(list.organizer?.name, "Me", "Expected me to be found as organizer")
        let other = InviteeList(me: nil, others: [Invitee(name: "O", email: "o@x.com", isOrganizer: true)])
        XCTAssertEqual(other.organizer?.name, "O", "Expected the organizer among others")
        XCTAssertNil(InviteeList.empty.me)
        XCTAssertTrue(InviteeList.empty.others.isEmpty)
        XCTAssertEqual(InviteeList.empty.hiddenCount, 0)
    }

    func testParticipantMappings() {
        let statuses: [(EKParticipantStatus, InviteeResponse)] = [
            (.accepted, .accepted), (.declined, .declined), (.tentative, .tentative), (.pending, .pending),
            (.completed, .accepted), (.inProcess, .accepted), (.delegated, .unknown), (.unknown, .unknown),
        ]
        for (status, expected) in statuses {
            XCTAssertEqual(CalendarStore.inviteeResponse(for: status), expected,
                           "Expected participant status \(status.rawValue) to map to \(expected)")
        }
        XCTAssertTrue(CalendarStore.isPerson(.person))
        XCTAssertTrue(CalendarStore.isPerson(.unknown))
        XCTAssertFalse(CalendarStore.isPerson(.room))
        XCTAssertFalse(CalendarStore.isPerson(.resource))
        XCTAssertFalse(CalendarStore.isPerson(.group))
    }

    func testEventWithoutAttendeesHasNoInvitees() throws {
        let store = EKEventStore()
        let cal = EKCalendar(for: .event, eventStore: store)
        cal.title = "Work"
        let event = EKEvent(eventStore: store)
        event.calendar = cal
        event.title = "Standup"
        event.startDate = Date(timeIntervalSince1970: 1_800_000_000)
        event.endDate = event.startDate.addingTimeInterval(1800)
        XCTAssertEqual(CalendarStore.rawInvitees(of: event), [], "Expected no raw invitees without attendees")
        let mapped = try XCTUnwrap(CalendarStore.map(event))
        XCTAssertEqual(mapped.invitees, InviteeList.empty, "Expected empty invitees for an event without attendees")
    }

    func testDingEventCarriesInvitees() {
        let a = DingEvent.test("a", startingIn: 600)
        XCTAssertEqual(a.invitees, InviteeList.empty, "Expected a new event to have empty invitees")
        var b = a
        b.invitees = InviteeList(me: nil, others: [Invitee(name: "Zed", email: "z@x.com")])
        XCTAssertNotEqual(a, b, "Expected events differing only in invitees to be unequal")
    }

    func testAssistantsNeverSeeInvitees() throws {
        let fake = FakeCalendar()
        let model = AppModel.test(calendar: fake)
        let now = Date()
        var event = DingEvent.test("m1", startingIn: 3600, from: now)
        event.invitees = InviteeList(me: nil, others: [Invitee(name: "Zed Test", email: "zed@test.example")])
        fake.stubEvents = [event]
        model.reload()
        suite.set(true, forKey: Pref.controlReadSchedule)
        suite.set(true, forKey: Pref.controlOpenMeetings)
        let service = model.makeControlService()
        let responses = [
            service.handle(ControlRequest(method: "get_next_meeting")),
            service.handle(ControlRequest(method: "list_meetings", params: ["days": .int(7)])),
        ]
        for response in responses {
            XCTAssertTrue(response.ok, "Expected the control request to succeed")
            let data = try JSONEncoder().encode(response.result)
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertTrue(text.contains("m1"), "Expected the meeting itself to be listed, got \(text)")
            XCTAssertFalse(text.contains("Zed Test"), "Expected no invitee name in what assistants see")
            XCTAssertFalse(text.contains("zed@test.example"), "Expected no invitee email in what assistants see")
            XCTAssertFalse(text.contains("invitees"), "Expected no invitees field in what assistants see")
        }
    }
}
