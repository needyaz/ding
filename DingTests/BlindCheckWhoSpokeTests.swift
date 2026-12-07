import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindCheckWhoSpokeTests: IsolatedDefaultsTestCase {
    private func line(_ ms: Int, _ id: String, _ text: String) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: ms + 100, track: id == "me" ? .me : .them, text: text, speakerID: id)
    }

    private var root = FileManager.default.temporaryDirectory

    private func seeded() -> (AppModel, [TranscriptLine]) {
        let lines = [line(0, "me", "hello"), line(100, "1", "one a"), line(200, "2", "two a"), line(300, "1", "one b")]
        let speakers: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "1", name: "Sam", isGuess: true),
                                          .voice(id: "2", number: 2)]
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindCheck-\(UUID().uuidString)")
        let meetings = MeetingsModel(store: MeetingStore(root: root))
        meetings.upsert(MeetingRecord(id: "m1", eventID: "e", title: "Weekly sync", start: Date(timeIntervalSince1970: 0),
                                      end: Date(timeIntervalSince1970: 600), lines: lines, isFinal: true, speakers: speakers))
        return (AppModel.test(meetings: meetings), lines)
    }

    func testSettingTitlesDefaultAndReadBack() {
        XCTAssertEqual(CheckWhoSpoke.allCases.map(\.title), ["Off", "Only when unsure", "After every meeting"])
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .onlyWhenUnsure, "Expected the default to be Only when unsure")
        Pref.checkWhoSpokeSetting = .afterEveryMeeting
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .afterEveryMeeting, "Expected the changed value to be read back")
        XCTAssertEqual(Pref.defaults.string(forKey: Pref.checkWhoSpoke), "afterEveryMeeting")
    }

    func testNotifierPostsOncePerMeetingAndRespectsSetting() {
        let fake = FakeCheckNotifier()
        var setting = CheckWhoSpoke.onlyWhenUnsure
        let notifier = CheckNotifier(notifier: fake, setting: { setting })
        let unsure: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isGuess: true)]
        notifier.meetingFinished(meetingID: "m1", meetingTitle: "Weekly sync", speakers: unsure)
        notifier.meetingFinished(meetingID: "m1", meetingTitle: "Weekly sync", speakers: unsure)
        XCTAssertEqual(fake.posted.count, 1, "Expected one notification for the meeting, not two")
        XCTAssertEqual(fake.posted.first?.title, "Check who spoke in Weekly sync")
        XCTAssertEqual(fake.posted.first?.meetingID, "m1")
        let named: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isUserSet: true)]
        notifier.meetingFinished(meetingID: "m2", meetingTitle: "B", speakers: named)
        XCTAssertEqual(fake.posted.count, 1, "Expected nothing for named voices when only unsure")
        setting = .afterEveryMeeting
        notifier.meetingFinished(meetingID: "m3", meetingTitle: "C", speakers: named)
        XCTAssertEqual(fake.posted.count, 2, "Expected a notification after every meeting")
        setting = .off
        notifier.meetingFinished(meetingID: "m4", meetingTitle: "D", speakers: unsure)
        XCTAssertEqual(fake.posted.count, 2, "Expected Off to send nothing")
        XCTAssertEqual(CheckNotifier.meetingID(fromNotificationUserInfo: [checkMeetingID: "m9"]), "m9")
        XCTAssertNil(CheckNotifier.meetingID(fromNotificationUserInfo: [:]))
    }

    func testOpenCheckThenClosingChangesNothing() {
        let (model, _) = seeded()
        let before = model.speakers(meetingID: "m1")
        model.openCheck(meetingID: "m1")
        XCTAssertEqual(model.checkSheetMeetingID, "m1")
        model.closeCheck()
        XCTAssertNil(model.checkSheetMeetingID)
        XCTAssertEqual(model.speakers(meetingID: "m1"), before, "Expected closing the sheet to leave every label as it was")
        XCTAssertEqual(model.meetings.knownNames(), [], "Expected no stored name")
    }

    func testConfirmingOneRowLeavesTheOthers() {
        let (model, _) = seeded()
        model.confirmSpeaker("1", meetingID: "m1")
        let after = model.speakers(meetingID: "m1")
        let sam = after.first { $0.id == "1" }
        XCTAssertEqual(sam?.label, "Sam")
        XCTAssertEqual(sam?.isUserSet, true)
        XCTAssertEqual(after.first { $0.id == "2" }?.label, "Speaker 2", "Expected the other row unchanged")
        XCTAssertEqual(model.meetings.knownNames(), ["Sam"])
    }

    func testPickedNameAppliesToAllLinesAndSurvivesReload() throws {
        let (model, _) = seeded()
        model.nameSpeaker("2", as: "Alex", meetingID: "m1")
        let reread = MeetingsModel(store: MeetingStore(root: root))
        let rec = try XCTUnwrap(reread.records.first { $0.id == "m1" })
        let alex = try XCTUnwrap(rec.speakers?.first { $0.id == "2" })
        XCTAssertEqual(alex.label, "Alex", "Expected the picked name after reading the store again")
        XCTAssertTrue(alex.isUserSet)
        XCTAssertEqual(rec.lines.filter { $0.speakerID == "2" }.count, 1)
    }
}
