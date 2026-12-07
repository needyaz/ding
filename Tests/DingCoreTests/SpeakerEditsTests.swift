import XCTest
@testable import DingCore

final class SpeakerEditsTests: DingCoreTestCase {
    private func line(_ ms: Int, _ speaker: String, _ text: String = "x", prints: [VoicePrint]? = nil) -> TranscriptLine {
        var l = TranscriptLine(startMs: ms, endMs: ms + 100, track: speaker == "me" ? .me : .them, text: text, prints: prints)
        l.speakerID = speaker
        return l
    }

    func testNameOnSpeakerNumberGivesUserSetName() {
        let result = SpeakerEdits.name("2", as: " Sam ", in: [.voice(id: "2", number: 2)])
        XCTAssertEqual(result.first?.label, "Sam")
        XCTAssertEqual(result.first?.isUserSet, true)
        XCTAssertEqual(result.first?.isGuess, false)
    }

    func testNameOfExistingSpeakerMergesKeepingTheOther() {
        let speakers: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isGuess: true), .voice(id: "2", number: 2)]
        let result = SpeakerEdits.name("2", as: "  sAM ", in: speakers)
        XCTAssertEqual(result.map(\.id), ["1"])
        XCTAssertEqual(result.first?.label, "Sam")
        XCTAssertEqual(result.first?.isUserSet, true)
    }

    func testEmptyNameChangesNothing() {
        let speakers: [MeetingSpeaker] = [.voice(id: "2", number: 2)]
        XCTAssertEqual(SpeakerEdits.name("2", as: "   ", in: speakers), speakers)
    }

    func testConfirm() {
        let guess: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isGuess: true)]
        let confirmed = SpeakerEdits.confirm("1", in: guess)
        XCTAssertEqual(confirmed.first?.label, "Sam")
        XCTAssertEqual(confirmed.first?.isUserSet, true)
        let anonymous: [MeetingSpeaker] = [.voice(id: "2", number: 2)]
        XCTAssertEqual(SpeakerEdits.confirm("2", in: anonymous), anonymous)
    }

    func testMergeMovesLinesAndUserSetName() {
        let lines = [line(0, "A"), line(10, "B"), line(20, "A")]
        let speakers: [MeetingSpeaker] = [.voice(id: "A", number: 1), .voice(id: "B", name: "Kim", isUserSet: true)]
        let result = SpeakerEdits.merge("B", into: "A", lines: lines, speakers: speakers)
        XCTAssertEqual(result.lines.map(\.speakerID), ["A", "A", "A"])
        XCTAssertEqual(result.lines.map(\.startMs), [0, 10, 20])
        XCTAssertEqual(result.speakers.map(\.id), ["A"])
        XCTAssertEqual(result.speakers.first?.label, "Kim")
        XCTAssertEqual(result.speakers.first?.isUserSet, true)
    }

    func testMergeWithYouChangesNothing() {
        let lines = [line(0, "me"), line(10, "1")]
        let speakers: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "1", number: 1)]
        for (from, into) in [("me", "1"), ("1", "me")] {
            let result = SpeakerEdits.merge(from, into: into, lines: lines, speakers: speakers)
            XCTAssertEqual(result.lines, lines)
            XCTAssertEqual(result.speakers, speakers)
        }
    }

    func testSplitMovesTheRestToANewSpeaker() {
        let print = VoicePrint(values: [1, 2])
        let lines = (0..<5).map { line($0 * 10, "1", "l\($0)", prints: [print]) }
        let speakers: [MeetingSpeaker] = [.voice(id: "1", number: 1), .voice(id: "2", number: 2)]
        let result = SpeakerEdits.split("1", atLine: 2, lines: lines, speakers: speakers)
        XCTAssertEqual(result.lines.map(\.speakerID), ["1", "1", "3", "3", "3"])
        XCTAssertEqual(result.speakers.last?.label, "Speaker 3")
        XCTAssertEqual(result.speakers.last?.isUserSet, false)
        XCTAssertTrue(result.lines.allSatisfy { $0.prints == [print] })
    }

    func testSplitFollowsTheLineIndexEvenWithEqualStartTimes() {
        let lines = (0..<4).map { line(0, "1", "l\($0)") }
        let result = SpeakerEdits.split("1", atLine: 2, lines: lines, speakers: [.voice(id: "1", number: 1)])
        XCTAssertEqual(result.lines.map(\.speakerID), ["1", "1", "2", "2"])
        XCTAssertEqual(result.lines.map(\.text), ["l0", "l1", "l2", "l3"])
    }

    func testSplitAtAVoicesFirstLineLeavesNoEmptySpeaker() {
        let lines = [line(0, "1"), line(10, "1"), line(20, "2")]
        let result = SpeakerEdits.split("1", atLine: 0, lines: lines, speakers: [.voice(id: "1", number: 1), .voice(id: "2", number: 2)])
        XCTAssertEqual(result.lines.map(\.speakerID), ["3", "3", "2"])
        XCTAssertEqual(result.speakers.map(\.id), ["2", "3"])
    }

    func testSplitOfOtherSpeakersLineOrYouChangesNothing() {
        let lines = [line(0, "me"), line(10, "1"), line(20, "2")]
        let speakers: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "1", number: 1), .voice(id: "2", number: 2)]
        let wrongLine = SpeakerEdits.split("1", atLine: 2, lines: lines, speakers: speakers)
        XCTAssertEqual(wrongLine.lines, lines)
        XCTAssertEqual(wrongLine.speakers, speakers)
        let you = SpeakerEdits.split("me", atLine: 0, lines: lines, speakers: speakers)
        XCTAssertEqual(you.lines, lines)
        XCTAssertEqual(you.speakers, speakers)
    }

    func testPickChoices() {
        let invitees = [Invitee(name: "Sam", email: nil), Invitee(name: "Kim", email: nil), Invitee(name: "Lee", email: nil)]
        let speakers: [MeetingSpeaker] = [.voice(id: "1", name: "Sam", isUserSet: true), .voice(id: "2", name: "Lee", isGuess: true)]
        XCTAssertEqual(SpeakerEdits.pickChoices(invitees: invitees, speakers: speakers, for: "2", known: ["kim", "Ana", "ANA"]),
                       ["Kim", "Lee", "Ana"])
    }
}
