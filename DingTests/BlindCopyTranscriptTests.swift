import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindCopyTranscriptTests: IsolatedDefaultsTestCase {
    private func line(_ ms: Int, _ track: RecorderTrack, _ id: String, _ text: String) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: ms + 500, track: track, text: text, speakerID: id)
    }

    private func modelWith(lines: [TranscriptLine], speakers: [MeetingSpeaker]?, select: Bool = true) -> AppModel {
        let model = AppModel.test()
        model.meetings.upsert(MeetingRecord(id: "m1", eventID: "e1", title: "Sync", start: Date(timeIntervalSince1970: 1000),
                                            end: Date(timeIntervalSince1970: 2000), lines: lines, isFinal: true,
                                            speakers: speakers), persist: false)
        if select { model.meetings.selectedID = "m1" }
        return model
    }

    private func copied(_ model: AppModel) -> [String] {
        var out: [String] = []
        model.copyTranscript(copy: { out.append($0) })
        return out
    }

    func testButtonIsNamedCopyTranscript() {
        XCTAssertEqual(MeetingsView.copyTranscriptLabel, "Copy transcript", "Expected the button title to be Copy transcript")
    }

    func testCopiesOneLinePerTranscriptLineWithClockSpeakerAndText() {
        let lines = [line(0, .me, "me", "Hello all"), line(12_000, .them, "2", "Hi there"), line(65_000, .them, "3", "Bye")]
        let speakers: [MeetingSpeaker] = [.voice(id: "me", isMe: true), .voice(id: "2", name: "Sam", isUserSet: true),
                                          .voice(id: "3", number: 3)]
        let model = modelWith(lines: lines, speakers: speakers)
        let expected = [
            "\(TranscriptFormat.clock(ms: 0)) You: Hello all",
            "\(TranscriptFormat.clock(ms: 12_000)) Sam: Hi there",
            "\(TranscriptFormat.clock(ms: 65_000)) Speaker 3: Bye",
        ].joined(separator: "\n")
        XCTAssertEqual(model.selectedTranscriptText, expected, "Expected one 'clock speaker: text' line per transcript line, in order")
        XCTAssertEqual(copied(model), [expected], "Expected the copy action to hand the full text over exactly once")
    }

    func testGuessedSpeakerKeepsQuestionMark() {
        let model = modelWith(lines: [line(12_000, .them, "2", "Hi")],
                              speakers: [.voice(id: "2", name: "Sam", isGuess: true)])
        XCTAssertEqual(model.selectedTranscriptText, "\(TranscriptFormat.clock(ms: 12_000)) Sam?: Hi",
                       "Expected a guessed name to be copied with its question mark")
    }

    func testRenamedSpeakerShowsNewNameOnTheirLines() {
        let lines = [line(0, .them, "2", "One"), line(1_000, .them, "3", "Two"), line(2_000, .them, "2", "Three")]
        let model = modelWith(lines: lines, speakers: [.voice(id: "2", number: 2), .voice(id: "3", number: 3)])
        model.nameSpeaker("2", as: "Kim", meetingID: "m1")
        let expected = [
            "\(TranscriptFormat.clock(ms: 0)) Kim: One",
            "\(TranscriptFormat.clock(ms: 1_000)) Speaker 3: Two",
            "\(TranscriptFormat.clock(ms: 2_000)) Kim: Three",
        ].joined(separator: "\n")
        XCTAssertEqual(copied(model), [expected], "Expected the copied text to use the new name on that speaker's lines")
    }

    func testNothingCopiedWithoutSelectionOrWithoutLines() {
        let unselected = modelWith(lines: [line(0, .them, "2", "Hi")], speakers: [.voice(id: "2", number: 2)], select: false)
        XCTAssertNil(unselected.selectedTranscriptText, "Expected no text with no meeting selected")
        XCTAssertEqual(copied(unselected), [], "Expected nothing copied with no meeting selected")
        let empty = modelWith(lines: [], speakers: nil)
        XCTAssertNil(empty.selectedTranscriptText, "Expected no text for a meeting without lines")
        XCTAssertEqual(copied(empty), [], "Expected nothing copied for a meeting without lines")
        let ghost = modelWith(lines: [line(0, .them, "2", "Hi")], speakers: nil)
        ghost.meetings.selectedID = "nope"
        XCTAssertNil(ghost.selectedTranscriptText, "Expected no text when the selected id matches no meeting")
    }
}
