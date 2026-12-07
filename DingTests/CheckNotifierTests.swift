import XCTest
import DingCore
@testable import Ding

@MainActor
final class CheckNotifierTests: XCTestCase {
    private let unsure = [MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true)]
    private let sure = [MeetingSpeaker.voice(id: "1", name: "Sam", isUserSet: true)]

    private func make(_ setting: CheckWhoSpoke) -> (CheckNotifier, FakeCheckNotifier) {
        let fake = FakeCheckNotifier()
        return (CheckNotifier(notifier: fake, setting: { setting }), fake)
    }

    func testPostsOncePerMeeting() {
        let (notifier, fake) = make(.onlyWhenUnsure)
        notifier.meetingFinished(meetingID: "m", meetingTitle: "Weekly sync", speakers: unsure)
        notifier.meetingFinished(meetingID: "m", meetingTitle: "Weekly sync", speakers: unsure)
        XCTAssertEqual(fake.posted.map(\.title), ["Check who spoke in Weekly sync"])
        XCTAssertEqual(fake.posted.map(\.meetingID), ["m"])
    }

    func testOffPostsNothing() {
        let (notifier, fake) = make(.off)
        notifier.meetingFinished(meetingID: "m", meetingTitle: "T", speakers: unsure)
        XCTAssertTrue(fake.posted.isEmpty)
    }

    func testNamedVoices() {
        let (unsureOnly, quiet) = make(.onlyWhenUnsure)
        unsureOnly.meetingFinished(meetingID: "m", meetingTitle: "T", speakers: sure)
        XCTAssertTrue(quiet.posted.isEmpty)
        let (always, loud) = make(.afterEveryMeeting)
        always.meetingFinished(meetingID: "m", meetingTitle: "T", speakers: sure)
        XCTAssertEqual(loud.posted.count, 1)
    }

    func testMeetingIDFromUserInfo() {
        XCTAssertEqual(CheckNotifier.meetingID(fromNotificationUserInfo: [checkMeetingID: "m1"]), "m1")
        XCTAssertNil(CheckNotifier.meetingID(fromNotificationUserInfo: ["url": "x"]))
    }
}
