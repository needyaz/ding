import XCTest
@testable import DingCore

final class InviteeReaderTests: DingCoreTestCase {
    private func raw(_ name: String?, _ address: String?, me: Bool = false, organizer: Bool = false,
                     person: Bool = true, response: InviteeResponse = .unknown) -> RawInvitee {
        RawInvitee(name: name, address: address, isCurrentUser: me, isOrganizer: organizer, isPerson: person, response: response)
    }

    func testEmail() {
        XCTAssertEqual(InviteeReader.email(fromAddress: "mailto:Riley@Acme.com "), "riley@acme.com")
        XCTAssertEqual(InviteeReader.email(fromAddress: "MAILTO:riley@acme.com"), "riley@acme.com")
        XCTAssertNil(InviteeReader.email(fromAddress: "tel:+15551234567"))
        XCTAssertNil(InviteeReader.email(fromAddress: ""))
        XCTAssertNil(InviteeReader.email(fromAddress: nil))
        XCTAssertNil(InviteeReader.email(fromAddress: "mailto:"))
    }

    func testDisplayName() {
        XCTAssertEqual(InviteeReader.displayName(name: "Okafor, Riley", email: nil), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: "riley.okafor@acme.com"), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: "riley.okafor@acme.com", email: "riley.okafor@acme.com"), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: "sam_lee-2@acme.com"), "Sam Lee")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: "42@acme.com"), "Unknown")
        XCTAssertEqual(InviteeReader.displayName(name: "  Riley   Okafor ", email: nil), "Riley Okafor")
        XCTAssertEqual(InviteeReader.displayName(name: "A, B, C", email: nil), "A, B, C")
        XCTAssertEqual(InviteeReader.displayName(name: nil, email: nil), "Unknown")
    }

    func testReadSeparatesMeOthersAndNonPeople() {
        let list = InviteeReader.read([
            raw("Me", "mailto:me@x.com", me: true),
            raw("Ann", "mailto:ann@x.com"),
            raw("Room 1", "mailto:room@x.com", person: false),
            raw("Bob", "mailto:bob@x.com"),
            raw("Team", "mailto:team@x.com", person: false),
        ])
        XCTAssertEqual(list.me?.email, "me@x.com")
        XCTAssertEqual(list.others.map(\.name), ["Ann", "Bob"])
    }

    func testReadMergesDuplicates() {
        let list = InviteeReader.read([
            raw("A", "mailto:a@x.com"),
            raw("A", "mailto:A@X.com", organizer: true, response: .accepted),
        ])
        XCTAssertEqual(list.others.count, 1)
        XCTAssertTrue(list.others[0].isOrganizer)
        XCTAssertEqual(list.others[0].response, .accepted)
    }

    func testReadDropsCurrentUserAliasesAndOwnEmail() {
        let list = InviteeReader.read([
            raw("Me", "mailto:me@x.com", me: true),
            raw("Me again", "mailto:other@x.com", me: true),
            raw("Me too", "mailto:ME@x.com"),
            raw("Ann", "mailto:ann@x.com"),
        ])
        XCTAssertEqual(list.others.map(\.email), ["ann@x.com"])
    }

    func testReadCapsOthers() {
        let people = (0..<53).map { raw("P\($0)", "mailto:p\($0)@x.com") }
        let list = InviteeReader.read(people)
        XCTAssertEqual(list.others.count, InviteeReader.maxOthers)
        XCTAssertEqual(list.hiddenCount, 3)
        XCTAssertEqual(list.others.first?.email, "p0@x.com")
        XCTAssertEqual(list.others.last?.email, "p49@x.com")
    }

    func testCandidatesAndOrganizer() {
        let others = [
            Invitee(name: "D", email: "d@x.com", response: .declined),
            Invitee(name: "T", email: "t@x.com", response: .tentative),
            Invitee(name: "P", email: "p@x.com", response: .pending),
            Invitee(name: "U", email: "u@x.com"),
        ]
        let list = InviteeList(me: nil, others: others)
        XCTAssertEqual(list.candidates.map(\.name), ["T", "P", "U"])
        XCTAssertNil(list.organizer)
        let mine = InviteeList(me: Invitee(name: "Me", email: "m@x.com", isOrganizer: true), others: others)
        XCTAssertEqual(mine.organizer?.name, "Me")
        let theirs = InviteeList(me: nil, others: [Invitee(name: "O", email: "o@x.com", isOrganizer: true)])
        XCTAssertEqual(theirs.organizer?.name, "O")
        XCTAssertNil(InviteeList.empty.me)
        XCTAssertTrue(InviteeList.empty.others.isEmpty)
        XCTAssertEqual(InviteeList.empty.hiddenCount, 0)
    }

    func testReadMergesNamesWithoutEmail() {
        let same = InviteeReader.read([raw("Pat Lee", nil), raw("pat lee", nil)])
        XCTAssertEqual(same.others.count, 1)
        let different = InviteeReader.read([raw("Pat Lee", nil), raw("Sam Roe", nil)])
        XCTAssertEqual(different.others.count, 2)
    }

    func testEventDefaultsToNoInviteesAndComparesThem() {
        let start = date(2026, 11, 9, 9, 0)
        let a = DingEvent(id: "e", title: "t", start: start, end: start.addingTimeInterval(60))
        XCTAssertEqual(a.invitees, .empty)
        var b = a
        b.invitees = InviteeList(others: [Invitee(name: "Ann", email: nil)])
        XCTAssertNotEqual(a, b)
    }
}
