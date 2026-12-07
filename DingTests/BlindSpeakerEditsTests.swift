import XCTest
import DingCore
@testable import Ding

final class BlindSpeakerEditsTests: XCTestCase {
    private func line(_ ms: Int, _ id: String, _ text: String = "x", prints: [VoicePrint]? = nil) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: ms + 100, track: id == "me" ? .me : .them, text: text, prints: prints, speakerID: id)
    }

    func testNamingASpeakerSetsLabelAndUserSet() {
        let out = SpeakerEdits.name("2", as: "  Sam ", in: [.voice(id: "1", number: 1), .voice(id: "2", number: 2)])
        let s = out.first { $0.id == "2" }
        XCTAssertEqual(s?.label, "Sam", "Expected the label to become just the name")
        XCTAssertEqual(s?.isUserSet, true, "Expected the name to count as set by the user")
        XCTAssertEqual(s?.isGuess, false, "Expected no question mark after a pick")
    }

    func testNamingLikeAnExistingSpeakerMergesAndEmptyNameChangesNothing() {
        let speakers: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isUserSet: true), .voice(id: "2", number: 2)]
        let out = SpeakerEdits.name("2", as: " sAM ", in: speakers)
        XCTAssertEqual(out.count, 1, "Expected the two speakers to be merged into one")
        XCTAssertEqual(out.first?.label, "Sam", "Expected the existing label to be kept")
        XCTAssertEqual(SpeakerEdits.name("2", as: "   ", in: speakers), speakers, "Expected a blank name to change nothing")
    }

    func testConfirmTurnsGuessIntoNameButNotSpeakerN() {
        let guess = SpeakerEdits.confirm("1", in: [.voice(id: "1", name: "Sam", isGuess: true)])
        XCTAssertEqual(guess.first?.label, "Sam", "Expected Sam? to become Sam")
        XCTAssertEqual(guess.first?.isUserSet, true, "Expected the confirmed name to be user set")
        let plain: [MeetingSpeaker] = [.voice(id: "2", number: 2)]
        XCTAssertEqual(SpeakerEdits.confirm("2", in: plain), plain, "Expected Speaker 2 to be unchanged by confirm")
    }

    func testMergeMovesLinesKeepsOrderAndUserName() {
        let lines = [line(0, "A"), line(100, "B"), line(200, "A"), line(300, "B")]
        let speakers: [MeetingSpeaker] = [.voice(id: "A", number: 1), .voice(id: "B", name: "Riley", isUserSet: true)]
        let out = SpeakerEdits.merge("B", into: "A", lines: lines, speakers: speakers)
        XCTAssertEqual(out.lines.map(\.startMs), [0, 100, 200, 300], "Expected line order kept")
        XCTAssertTrue(out.lines.allSatisfy { $0.speakerID == "A" }, "Expected no line left with id B")
        XCTAssertEqual(out.speakers.map(\.id), ["A"], "Expected B removed from the speakers")
        XCTAssertEqual(out.speakers.first?.label, "Riley", "Expected the user-set name to move to A")
        XCTAssertEqual(out.speakers.first?.isUserSet, true)
        let me: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "A", number: 1)]
        let l2 = [line(0, "me"), line(100, "A")]
        let r1 = SpeakerEdits.merge("me", into: "A", lines: l2, speakers: me)
        XCTAssertEqual(r1.lines, l2, "Expected merging You to change nothing")
        XCTAssertEqual(r1.speakers, me)
        let r2 = SpeakerEdits.merge("A", into: "me", lines: l2, speakers: me)
        XCTAssertEqual(r2.lines, l2, "Expected merging into You to change nothing")
        XCTAssertEqual(r2.speakers, me)
    }

    func testSplitGivesTheTailANewSpeaker() {
        let p = (0..<5).map { VoicePrint(values: [Float($0), 1]) }
        let lines = (0..<5).map { line($0 * 100, "1", "t\($0)", prints: [p[$0]]) } + [line(600, "2")]
        let speakers: [MeetingSpeaker] = [.voice(id: "1", number: 1), .voice(id: "2", number: 2)]
        let out = SpeakerEdits.split("1", atLine: 2, lines: lines, speakers: speakers)
        XCTAssertEqual(out.lines.prefix(2).map(\.speakerID), ["1", "1"], "Expected the first two lines to keep the speaker")
        let moved = Array(out.lines[2..<5])
        XCTAssertEqual(Set(moved.map(\.speakerID)).count, 1)
        let newID = moved[0].speakerID
        XCTAssertNotEqual(newID, "1")
        XCTAssertEqual(out.lines[5].speakerID, "2")
        XCTAssertEqual(moved.map { $0.prints ?? [] }, [[p[2]], [p[3]], [p[4]]], "Expected each moved line to keep its voice print")
        let fresh = out.speakers.first { $0.id == newID }
        XCTAssertEqual(fresh?.label, "Speaker 3", "Expected the next free number")
        XCTAssertEqual(fresh?.isUserSet, false)
        let wrong = SpeakerEdits.split("1", atLine: 5, lines: lines, speakers: speakers)
        XCTAssertEqual(wrong.lines, lines, "Expected a line of another speaker to change nothing")
        XCTAssertEqual(wrong.speakers, speakers)
    }

    func testPickChoices() {
        let invitees = [Invitee(name: "Sam", email: nil), Invitee(name: "Riley", email: nil), Invitee(name: "Jo", email: nil)]
        let speakers: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isUserSet: true), .voice(id: "2", name: "Jo", isGuess: true)]
        let out = SpeakerEdits.pickChoices(invitees: invitees, speakers: speakers, for: "2", known: ["riley", "Alex", "ALEX", "sam"])
        XCTAssertEqual(out, ["Riley", "Jo", "Alex", "sam"])
    }

    func testCheckNoticeDecisionsTitleAndRows() {
        let named: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "1", name: "Sam", isUserSet: true)]
        let unsure: [MeetingSpeaker] = named + [.voice(id: "2", name: "Jo", isGuess: true)]
        XCTAssertFalse(CheckNotice.decide(setting: .off, speakers: unsure))
        XCTAssertTrue(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: unsure))
        XCTAssertFalse(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: named))
        XCTAssertTrue(CheckNotice.decide(setting: .afterEveryMeeting, speakers: named))
        XCTAssertFalse(CheckNotice.decide(setting: .afterEveryMeeting, speakers: [.voice(id: "me", isMe: true)]))
        XCTAssertEqual(CheckNotice.title(meetingTitle: "Weekly sync"), "Check who spoke in Weekly sync")
        let long = String(repeating: "a", count: 200)
        let speakers: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "3", number: 3),
                                          .voice(id: "1", name: "Sam", isUserSet: true), .voice(id: "2", name: "Jo", isGuess: true)]
        let lines = [line(0, "3", "short"), line(100, "2", "hi"), line(200, "3", long), line(300, "1", "named")]
        let rows = CheckNotice.rows(speakers: speakers, lines: lines)
        XCTAssertEqual(rows.map(\.id), ["3", "2"], "Expected only unsure voices, in order of first appearance")
        XCTAssertEqual(rows[0].sample.count, 120)
        XCTAssertTrue(rows[0].sample.hasSuffix("…"))
        XCTAssertEqual(rows.map(\.canConfirm), [false, true])
    }
}
