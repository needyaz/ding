import XCTest
@testable import DingCore

final class CallNamingTests: XCTestCase {
    private func line(_ start: Int, _ voice: Int) -> TranscriptLine {
        TranscriptLine(startMs: start, endMs: start + 1000, track: .them, text: "x", speakerNumber: voice)
    }

    private func reading(_ at: Int, _ speaking: String?, own: String? = nil) -> CallReading {
        CallReading(atMs: at, window: CallWindowSnapshot(participants: ["Ana", "Ben"], speaking: speaking, ownName: own))
    }

    func testEachVoiceTakesTheNameHighlightedWhileItSpoke() {
        let lines = [line(0, 1), line(5000, 2)]
        let names = CallNaming.names(lines: lines, readings: [reading(500, "Ana"), reading(5500, "Ben")])
        XCTAssertEqual(names, ["1": "Ana", "2": "Ben"])
    }

    func testTheUsersNameIsNeverGivenEvenWhenNoRowIsMarkedAsTheUser() {
        let readings = [reading(100, "Ben"), reading(200, "Ben")]
        XCTAssertEqual(CallNaming.names(lines: [line(0, 1)], readings: readings), ["1": "Ben"])
        XCTAssertEqual(CallNaming.names(lines: [line(0, 1)], readings: readings, myName: " ben "), [:])
        XCTAssertEqual(CallNaming.names(lines: [line(0, 1)], readings: readings, myName: " "), ["1": "Ben"])
    }

    func testReadingsOutsideTheVoiceLinesDoNotCount() {
        XCTAssertEqual(CallNaming.names(lines: [line(0, 1)], readings: [reading(3000, "Ana")]), [:])
        XCTAssertEqual(CallNaming.names(lines: [line(0, 1)], readings: [reading(1000, "Ana")]), ["1": "Ana"])
    }

    func testALeaderNeedsMoreThanHalfAndTwiceTheNext() {
        let lines = [line(0, 1)]
        let split = [reading(100, "Ana"), reading(200, "Ben")]
        XCTAssertEqual(CallNaming.names(lines: lines, readings: split), [:])
        let half = [reading(100, "Ana"), reading(200, nil), reading(300, nil), reading(400, nil)]
        XCTAssertEqual(CallNaming.names(lines: lines, readings: half), [:])
        let twice = [reading(100, "Ana"), reading(200, "Ana"), reading(300, "Ben")]
        XCTAssertEqual(CallNaming.names(lines: lines, readings: twice), ["1": "Ana"])
        let notTwice = [reading(100, "Ana"), reading(200, "Ana"), reading(300, "Ben"), reading(400, "Ben")]
        XCTAssertEqual(CallNaming.names(lines: lines, readings: notTwice), [:])
    }

    func testTheUsersOwnNameIsNeverReturnedAndMyLinesAreIgnored() {
        let lines = [line(0, 1), TranscriptLine(startMs: 0, endMs: 1000, track: .me, text: "me")]
        let readings = [reading(100, "Ben", own: "BEN"), reading(200, "Ben")]
        XCTAssertEqual(CallNaming.names(lines: lines, readings: readings), [:])
    }

    func testAMeetingRecordWithoutReadingsStillDecodes() throws {
        let record = MeetingRecord(id: "a", eventID: "e", title: "t", start: Date(timeIntervalSince1970: 0),
                                   end: Date(timeIntervalSince1970: 60))
        XCTAssertNil(record.callReadings)
        let withReadings = MeetingRecord(id: "a", eventID: "e", title: "t", start: Date(timeIntervalSince1970: 0),
                                         end: Date(timeIntervalSince1970: 60), callReadings: [reading(1, "Ana")])
        let data = try JSONEncoder().encode(withReadings)
        XCTAssertEqual(try JSONDecoder().decode(MeetingRecord.self, from: data), withReadings)
    }
}
