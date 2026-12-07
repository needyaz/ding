import XCTest
@testable import DingCore

/// The list and the transcript of the Meetings window.
final class MeetingsWindowContentTests: DingCoreTestCase {
    private func meeting(_ id: String, hour: Int, lines: [TranscriptLine] = [], final: Bool = true,
                         note: SpeechProblem? = nil) -> MeetingRecord {
        MeetingRecord(id: id, eventID: id, title: "T\(id)", start: date(2026, 1, 1, hour), end: date(2026, 1, 1, hour, 10),
                      lines: lines, isFinal: final, speechNote: note)
    }

    private func make(_ meetings: [MeetingRecord], recording: String? = nil, selected: String? = nil) -> MeetingsWindowContent {
        MeetingsWindowContent.make(meetings: meetings, recordingID: recording, selectedID: selected) { "at \($0.timeIntervalSince1970)" }
    }

    func testNoMeetings() {
        let content = make([])
        XCTAssertEqual(content.emptyListText, "No recorded meetings yet.")
        XCTAssertEqual(content.detailText, "Select a meeting.")
        XCTAssertTrue(content.rows.isEmpty)
    }

    func testNewestFirstWithTheRecordingMarked() {
        let content = make([meeting("a", hour: 9), meeting("c", hour: 13), meeting("b", hour: 11)], recording: "b")
        XCTAssertEqual(content.rows.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(content.rows.map(\.isRecording), [false, true, false])
        XCTAssertEqual(content.rows[0].title, "Tc")
        XCTAssertEqual(content.rows[0].length, "10:00")
        XCTAssertEqual(content.rows[0].dateLine, "at \(date(2026, 1, 1, 13).timeIntervalSince1970)")
        XCTAssertNil(content.emptyListText)
    }

    func testSelectedMeetingShowsItsRows() {
        let line = TranscriptLine(startMs: 12_000, endMs: 13_000, track: .me, text: "text")
        let content = make([meeting("a", hour: 9, lines: [line])], selected: "a")
        XCTAssertEqual(content.transcriptRows, ["0:12 You: text"])
        XCTAssertNil(content.detailText)
    }

    func testTextsForAMeetingWithoutLines() {
        XCTAssertEqual(make([meeting("a", hour: 9, final: false)], selected: "a").detailText, "No transcript lines yet.")
        XCTAssertEqual(make([meeting("a", hour: 9)], selected: "a").detailText,
                       "No speech was recognised, so there is no transcript. The audio was deleted.")
        XCTAssertEqual(make([meeting("a", hour: 9, note: .unavailable)], selected: "a").detailText,
                       TranscriptFormat.speechMessage(.unavailable))
    }
}
