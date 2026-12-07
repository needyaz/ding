import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindCheckWhoSpokeTests: IsolatedDefaultsTestCase {
    private let unsure = [MeetingSpeaker.voice(id: "me", isMe: true), MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true)]
    private let named = [MeetingSpeaker.voice(id: "me", isMe: true), MeetingSpeaker.voice(id: "1", name: "Sam", isUserSet: true)]

    func testSettingTitlesDefaultAndReadBack() {
        XCTAssertEqual(CheckWhoSpoke.allCases.map(\.title), ["Off", "Only when unsure", "After every meeting"],
                       "Expected the three titles in order")
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .onlyWhenUnsure, "Expected 'Only when unsure' with fresh defaults")
        Pref.defaults.set(CheckWhoSpoke.afterEveryMeeting.rawValue, forKey: Pref.checkWhoSpoke)
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .afterEveryMeeting, "Expected the changed value to be read back")
    }

    func testNotifierPostsOnceWithTitleForUnsureSpeaker() {
        let fake = FakeCheckNotifier()
        let notifier = CheckNotifier(notifier: fake, setting: { .onlyWhenUnsure })
        notifier.meetingFinished(meetingID: "m1", meetingTitle: "Weekly sync", speakers: unsure)
        XCTAssertEqual(fake.posted.count, 1, "Expected one notification for an unsure voice")
        XCTAssertEqual(fake.posted.first?.title, "Check who spoke in Weekly sync")
        XCTAssertEqual(fake.posted.first?.meetingID, "m1")
        notifier.meetingFinished(meetingID: "m1", meetingTitle: "Weekly sync", speakers: unsure)
        XCTAssertEqual(fake.posted.count, 1, "Expected no second notification for the same meeting")
    }

    func testNotifierRespectsSetting() {
        let off = FakeCheckNotifier()
        CheckNotifier(notifier: off, setting: { .off }).meetingFinished(meetingID: "m", meetingTitle: "T", speakers: unsure)
        XCTAssertTrue(off.posted.isEmpty, "Expected nothing posted when Off")

        let quiet = FakeCheckNotifier()
        CheckNotifier(notifier: quiet, setting: { .onlyWhenUnsure }).meetingFinished(meetingID: "m", meetingTitle: "T", speakers: named)
        XCTAssertTrue(quiet.posted.isEmpty, "Expected nothing posted when all voices are named and the setting is 'Only when unsure'")

        let every = FakeCheckNotifier()
        CheckNotifier(notifier: every, setting: { .afterEveryMeeting }).meetingFinished(meetingID: "m", meetingTitle: "T", speakers: named)
        XCTAssertEqual(every.posted.count, 1, "Expected a notification after every meeting with named voices")
    }

    func testMeetingIDFromNotificationUserInfo() {
        XCTAssertEqual(CheckNotifier.meetingID(fromNotificationUserInfo: ["checkMeetingID": "m9"]), "m9")
        XCTAssertNil(CheckNotifier.meetingID(fromNotificationUserInfo: ["other": "m9"]), "Expected nil without the key")
    }
}
