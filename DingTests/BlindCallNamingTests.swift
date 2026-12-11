import XCTest
import DingCore

final class BlindCallNamingTests: XCTestCase {
    private func them(_ start: Int, _ end: Int, _ id: String) -> TranscriptLine {
        TranscriptLine(startMs: start, endMs: end, track: .them, text: "x", speakerID: id)
    }

    private func reading(_ at: Int, speaking: String?, own: String? = "Me") -> CallReading {
        CallReading(atMs: at, window: CallWindowSnapshot(participants: ["Ana", "Ben", "Me"], speaking: speaking, ownName: own))
    }

    func testEachVoiceGetsTheParticipantHighlightedWhileItSpoke() {
        let lines = [them(0, 4000, "1"), them(5000, 9000, "2")]
        let readings = [reading(1000, speaking: "Ana"), reading(2000, speaking: "Ana"), reading(6000, speaking: "Ben"),
                        reading(7000, speaking: "Ben")]
        let names = CallNaming.names(lines: lines, readings: readings)
        XCTAssertEqual(names["1"], "Ana", "Expected voice 1 to be named Ana, got \(names)")
        XCTAssertEqual(names["2"], "Ben", "Expected voice 2 to be named Ben, got \(names)")
    }

    func testAVoiceWithoutAClearLeaderStaysUnnamed() {
        let lines = [them(0, 4000, "1"), them(5000, 9000, "2")]
        let readings = [reading(1000, speaking: "Ana"), reading(2000, speaking: "Ana"), reading(6000, speaking: "Ben"),
                        reading(7000, speaking: "Ana")]
        let names = CallNaming.names(lines: lines, readings: readings)
        XCTAssertEqual(names["1"], "Ana", "Expected the clear leader to be named, got \(names)")
        XCTAssertNil(names["2"], "Expected no name when Ben and Ana were highlighted equally often, got \(names)")
    }

    func testTheUsersOwnNameIsNeverGivenToAnotherVoice() {
        let lines = [them(0, 4000, "1")]
        let readings = [reading(1000, speaking: "me"), reading(2000, speaking: "Me")]
        let names = CallNaming.names(lines: lines, readings: readings)
        XCTAssertNil(names["1"], "Expected the user's own name not to be given to another voice, got \(names)")
        let other = CallNaming.names(lines: lines, readings: [reading(1000, speaking: "Ana"), reading(2000, speaking: "Me")])
        XCTAssertNil(other["1"], "Expected no clear leader here, got \(other)")
        let one = CallNaming.names(lines: lines, readings: [reading(1000, speaking: "Ana")])
        XCTAssertEqual(one["1"], "Ana", "Expected one reading to be enough, got \(one)")
    }
}
