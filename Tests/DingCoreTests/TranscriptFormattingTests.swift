import XCTest
@testable import DingCore

/// The wording of transcript lines, lengths and the two speech messages.
final class TranscriptFormattingTests: DingCoreTestCase {
    private func line(_ track: RecorderTrack, _ text: String = "hello") -> TranscriptLine {
        TranscriptLine(startMs: 12_000, endMs: 13_000, track: track, text: text)
    }

    func testClock() {
        XCTAssertEqual(TranscriptFormat.clock(ms: 12_000), "0:12")
        XCTAssertEqual(TranscriptFormat.clock(ms: 3_723_000), "1:02:03")
        XCTAssertEqual(TranscriptFormat.clock(ms: 999), "0:00")
        XCTAssertEqual(TranscriptFormat.clock(ms: -5_000), "0:00")
    }

    func testRowNamesTheTrack() {
        XCTAssertEqual(TranscriptFormat.row(line(.me)), "0:12 You: hello")
        XCTAssertEqual(TranscriptFormat.row(line(.them)), "0:12 Others: hello")
    }

    func testTitleAndLength() {
        var m = MeetingRecord(id: "a", eventID: "e", title: "", start: date(2026, 1, 1), end: date(2026, 1, 1, 1))
        XCTAssertEqual(TranscriptFormat.listTitle(m), "Meeting")
        m.title = "Standup"
        XCTAssertEqual(TranscriptFormat.listTitle(m), "Standup")
        XCTAssertEqual(TranscriptFormat.length(m), "1:00:00")
    }

    func testSpeechMessages() {
        XCTAssertEqual(TranscriptFormat.speechMessage(.unavailable),
                       "Speech recognition is not available, so there is no transcript. The audio was deleted.")
        XCTAssertEqual(TranscriptFormat.speechMessage(.notAuthorized),
                       "No transcript: allow Ding to use speech recognition in System Settings. The audio was deleted.")
    }

    func testMergeSortsMeFirstOnATie() {
        let them = TranscriptLine(startMs: 1000, endMs: 2000, track: .them, text: "b")
        let me = TranscriptLine(startMs: 1000, endMs: 2000, track: .me, text: "a")
        let early = TranscriptLine(startMs: 0, endMs: 500, track: .them, text: "c")
        XCTAssertEqual(TranscriptFormat.merge([], adding: [them, me, early]), [early, me, them])
    }

    func testMergeReplacesSameIDAndDropsEmptyText() {
        let old = TranscriptLine(startMs: 1000, endMs: 2000, track: .me, text: "old")
        let new = TranscriptLine(startMs: 1000, endMs: 3000, track: .me, text: "new")
        let blank = TranscriptLine(startMs: 5000, endMs: 6000, track: .me, text: "   ")
        let merged = TranscriptFormat.merge([old], adding: [new, blank])
        XCTAssertEqual(merged, [new])
        XCTAssertEqual(TranscriptFormat.merge(merged, adding: [new, blank]), merged)
    }
}
