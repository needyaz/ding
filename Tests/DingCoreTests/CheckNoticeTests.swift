import XCTest
@testable import DingCore

final class CheckNoticeTests: DingCoreTestCase {
    private let me = MeetingSpeaker.voice(id: "me", isMe: true)
    private let guess = MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true)
    private let anonymous = MeetingSpeaker.voice(id: "2", number: 2)
    private let named = MeetingSpeaker.voice(id: "3", name: "Kim", isUserSet: true)

    func testDecide() {
        XCTAssertFalse(CheckNotice.decide(setting: .off, speakers: [guess, anonymous]))
        XCTAssertTrue(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: [me, guess]))
        XCTAssertTrue(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: [anonymous]))
        XCTAssertFalse(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: [me, named]))
        XCTAssertTrue(CheckNotice.decide(setting: .afterEveryMeeting, speakers: [me, named]))
        XCTAssertFalse(CheckNotice.decide(setting: .afterEveryMeeting, speakers: [me]))
    }

    func testTitle() {
        XCTAssertEqual(CheckNotice.title(meetingTitle: "Weekly sync"), "Check who spoke in Weekly sync")
    }

    func testRows() {
        func line(_ ms: Int, _ id: String, _ text: String) -> TranscriptLine {
            var l = TranscriptLine(startMs: ms, endMs: ms + 1, track: .them, text: text)
            l.speakerID = id
            return l
        }
        let long = String(repeating: "a", count: 130)
        let lines = [line(0, "2", "short"), line(1, "3", "named"), line(2, "1", "hi"), line(3, "1", long), line(4, "2", "a bit longer")]
        let rows = CheckNotice.rows(speakers: [guess, anonymous, named], lines: lines)
        XCTAssertEqual(rows.map(\.id), ["2", "1"])
        XCTAssertEqual(rows.map(\.canConfirm), [false, true])
        XCTAssertEqual(rows[0].sample, "a bit longer")
        XCTAssertEqual(rows[1].sample, String(repeating: "a", count: 119) + "…")
        XCTAssertEqual(rows[1].sample.count, 120)
    }
}
