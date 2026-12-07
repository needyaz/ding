import XCTest
import DingCore
@testable import Ding

final class BlindSpeakerEditsTests: XCTestCase {
    private func line(_ i: Int, _ id: String, _ text: String = "text", prints: [VoicePrint]? = nil) -> TranscriptLine {
        var l = TranscriptLine(startMs: i * 1000, endMs: i * 1000 + 500, track: id == "me" ? .me : .them, text: text,
                               speakerNumber: Int(id), prints: prints)
        l.speakerID = id
        return l
    }

    private let me = MeetingSpeaker.voice(id: "me", isMe: true)

    func testNamingSpeakerTwoSetsUserNameAndMergesOnSameNameInOtherCase() {
        let speakers = [me, MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true), MeetingSpeaker.voice(id: "2", number: 2)]
        let named = SpeakerEdits.name("2", as: "  Riley ", in: speakers)
        let riley = named.first { $0.id == "2" }
        XCTAssertEqual(riley?.label, "Riley", "Expected the typed name, trimmed, as the label")
        XCTAssertEqual(riley?.isUserSet, true, "Expected a typed name to be user set")
        XCTAssertEqual(riley?.isGuess, false, "Expected no question mark after naming")

        let merged = SpeakerEdits.name("2", as: " sAm ", in: speakers)
        XCTAssertEqual(merged.count, 2, "Expected the two speakers called Sam to become one; got \(merged.map(\.label))")
        XCTAssertEqual(merged.filter { !$0.isMe }.first?.label, "Sam", "Expected the speaker that already had the name to be kept")

        XCTAssertEqual(SpeakerEdits.name("2", as: "   ", in: speakers), speakers, "Expected an all-space name to change nothing")
        XCTAssertEqual(SpeakerEdits.name("2", as: "", in: speakers), speakers, "Expected an empty name to change nothing")
    }

    func testConfirmTurnsGuessIntoUserSetNameAndLeavesNumberedSpeaker() {
        let speakers = [MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true), MeetingSpeaker.voice(id: "2", number: 2)]
        let confirmed = SpeakerEdits.confirm("1", in: speakers)
        XCTAssertEqual(confirmed.first?.label, "Sam", "Expected 'Sam?' to become 'Sam'")
        XCTAssertEqual(confirmed.first?.isUserSet, true, "Expected a confirmed name to be user set")
        XCTAssertEqual(SpeakerEdits.confirm("2", in: speakers), speakers, "Expected confirming 'Speaker 2' to change nothing")
    }

    func testMergeMovesLinesKeepsOrderAndCarriesUserSetName() {
        let lines = [line(0, "1"), line(1, "2"), line(2, "1"), line(3, "2")]
        let speakers = [MeetingSpeaker.voice(id: "1", number: 1), MeetingSpeaker.voice(id: "2", name: "Riley", isUserSet: true)]
        let out = SpeakerEdits.merge("2", into: "1", lines: lines, speakers: speakers)
        XCTAssertFalse(out.lines.contains { $0.speakerID == "2" }, "Expected no line left with speaker 2")
        XCTAssertEqual(out.lines.map(\.startMs), lines.map(\.startMs), "Expected the line order to stay")
        XCTAssertEqual(out.speakers.map(\.id), ["1"], "Expected speaker 2 to be removed")
        XCTAssertEqual(out.speakers.first?.label, "Riley", "Expected the user-set name to move to the speaker kept")
        XCTAssertEqual(out.speakers.first?.isUserSet, true, "Expected the kept speaker to be user set")
    }

    func testMergeWithYouChangesNothing() {
        let lines = [line(0, "me"), line(1, "1")]
        let speakers = [me, MeetingSpeaker.voice(id: "1", number: 1)]
        let a = SpeakerEdits.merge("1", into: "me", lines: lines, speakers: speakers)
        XCTAssertEqual(a.lines, lines, "Expected merging into You to change no line")
        XCTAssertEqual(a.speakers, speakers, "Expected merging into You to change no speaker")
        let b = SpeakerEdits.merge("me", into: "1", lines: lines, speakers: speakers)
        XCTAssertEqual(b.lines, lines, "Expected merging You into another to change no line")
        XCTAssertEqual(b.speakers, speakers, "Expected merging You into another to change no speaker")
    }

    func testSplitMakesNewNumberedSpeakerFromChosenLineOnAndKeepsPrints() {
        let print = VoicePrint(values: [1, 2, 3])
        let ids = ["1", "1", "2", "1", "1", "1"]
        let lines = ids.enumerated().map { line($0.offset, $0.element, "l\($0.offset)", prints: $0.element == "1" ? [print] : nil) }
        let speakers = [MeetingSpeaker.voice(id: "1", number: 1), MeetingSpeaker.voice(id: "2", number: 2)]
        let out = SpeakerEdits.split("1", atLine: 3, lines: lines, speakers: speakers)
        let newOnes = out.speakers.filter { $0.number == 3 }
        XCTAssertEqual(newOnes.count, 1, "Expected a new 'Speaker 3'; got \(out.speakers.map(\.label))")
        let newID = newOnes.first?.id ?? "?"
        XCTAssertEqual(out.lines.map(\.speakerID), ["1", "1", "2", newID, newID, newID],
                       "Expected the third line of the voice and the ones after it to move to the new speaker")
        XCTAssertEqual(out.lines[3].prints, [print], "Expected a moved line to keep its voice print")
        XCTAssertNil(newOnes.first?.name)
        XCTAssertEqual(newOnes.first?.isUserSet, false)
    }

    func testSplitOnWrongLineOrYouChangesNothing() {
        let lines = [line(0, "me"), line(1, "1"), line(2, "2"), line(3, "1")]
        let speakers = [me, MeetingSpeaker.voice(id: "1", number: 1), MeetingSpeaker.voice(id: "2", number: 2)]
        let wrong = SpeakerEdits.split("1", atLine: 2, lines: lines, speakers: speakers)
        XCTAssertEqual(wrong.lines, lines, "Expected a line of another speaker to split nothing")
        XCTAssertEqual(wrong.speakers, speakers, "Expected no new speaker for a line of another speaker")
        let you = SpeakerEdits.split("me", atLine: 0, lines: lines, speakers: speakers)
        XCTAssertEqual(you.lines, lines, "Expected You to be unsplittable")
        XCTAssertEqual(you.speakers, speakers, "Expected You to get no new speaker")
    }

    func testPickChoicesLeaveOutNamesTakenByOthersAndRepeats() {
        let invitees = [Invitee(name: "Sam", email: nil), Invitee(name: "Riley", email: nil), Invitee(name: "Jo", email: nil)]
        let speakers = [MeetingSpeaker.voice(id: "1", name: "Sam", isUserSet: true), MeetingSpeaker.voice(id: "2", name: "Jo", isGuess: true)]
        let choices = SpeakerEdits.pickChoices(invitees: invitees, speakers: speakers, for: "2", known: ["riley", "Alex", "ALEX", "sam"])
        XCTAssertEqual(choices, ["Riley", "Jo", "Alex"],
                       "Expected free invitees (and the speaker's own name), then new known names, no repeats in any case")
    }

    func testDecideFollowsSettingAndUnsureVoices() {
        let named = [me, MeetingSpeaker.voice(id: "1", name: "Sam", isUserSet: true), MeetingSpeaker.voice(id: "2", name: "Jo")]
        let guess = [me, MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true)]
        let numbered = [me, MeetingSpeaker.voice(id: "1", number: 1)]
        for s in [named, guess, numbered] {
            XCTAssertFalse(CheckNotice.decide(setting: .off, speakers: s), "Expected Off never to notify")
        }
        XCTAssertTrue(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: guess), "Expected a 'Sam?' voice to notify")
        XCTAssertTrue(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: numbered), "Expected a 'Speaker 1' voice to notify")
        XCTAssertFalse(CheckNotice.decide(setting: .onlyWhenUnsure, speakers: named), "Expected only named voices not to notify")
        XCTAssertTrue(CheckNotice.decide(setting: .afterEveryMeeting, speakers: named), "Expected every-meeting to notify with named voices")
        XCTAssertFalse(CheckNotice.decide(setting: .afterEveryMeeting, speakers: [me]), "Expected no notice for a meeting with only You")
        XCTAssertEqual(CheckNotice.title(meetingTitle: "Weekly sync"), "Check who spoke in Weekly sync")
    }

    func testRowsShowLongestLineCutAndOnlyUnsureVoicesInOrder() {
        let long = String(repeating: "a", count: 200)
        let lines = [line(0, "2", "short"), line(1, "1", "Hi"), line(2, "2", long), line(3, "3", "named"), line(4, "me", "mine")]
        let speakers = [me, MeetingSpeaker.voice(id: "2", number: 2), MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true),
                        MeetingSpeaker.voice(id: "3", name: "Jo", isUserSet: true)]
        let rows = CheckNotice.rows(speakers: speakers, lines: lines)
        XCTAssertEqual(rows.map(\.id), ["2", "1"], "Expected only unsure voices, in order of first appearance")
        XCTAssertEqual(rows.first?.sample, String(repeating: "a", count: 119) + "…", "Expected the longest line cut to 120 characters ending in an ellipsis")
        XCTAssertEqual(rows.map(\.canConfirm), [false, true], "Expected only the guess to be confirmable")
        XCTAssertEqual(rows.last?.sample, "Hi")
    }
}
