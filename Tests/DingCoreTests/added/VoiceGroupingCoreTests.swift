import XCTest
@testable import DingCore

final class VoiceGroupingCoreTests: DingCoreTestCase {
    /// A print near one of eight directions, nudged a little by `jitter` so lines of a voice are alike, not equal.
    private func print(_ direction: Int, jitter: Int = 0) -> VoicePrint {
        var v = [Float](repeating: 0, count: 8)
        v[direction] = 1
        v[(direction + 1 + jitter % 6) % 8] += 0.05 * Float(jitter % 5)
        return VoicePrint(values: v)
    }

    /// Lines of `seconds` each, one after the other from `start`, all of one voice.
    private func lines(_ idPrefix: String, voice: Int, count: Int, seconds: Double, from start: Int) -> [LinePrints] {
        (0..<count).map { i in
            let s = start + i * Int(seconds * 1000)
            let line = VoiceLine(id: "\(idPrefix)\(i)", startMs: s, endMs: s + Int(seconds * 1000))
            return LinePrints(line: line, prints: [print(voice, jitter: i), print(voice, jitter: i + 1)])
        }
    }

    func testTwoVoicesTheOneWithMoreTimeIsFirst() {
        let input = lines("a", voice: 0, count: 6, seconds: 3, from: 0) + lines("b", voice: 3, count: 4, seconds: 3, from: 20_000)
        let g = VoiceGrouping.group(input)
        XCTAssertEqual(g.speakerCount, 2)
        XCTAssertEqual(g.speakerOfLine["a0"], 1)
        XCTAssertEqual(g.speakerOfLine["b0"], 2)
        XCTAssertEqual(Set(g.speakerOfLine.values), [1, 2])
    }

    func testThreeVoices() {
        let input = lines("a", voice: 0, count: 6, seconds: 3, from: 0) + lines("b", voice: 3, count: 5, seconds: 3, from: 20_000)
            + lines("c", voice: 5, count: 4, seconds: 3, from: 40_000)
        XCTAssertEqual(VoiceGrouping.group(input).speakerCount, 3)
    }

    func testOneVoiceInTwoNoisyHalvesIsOne() {
        let input = lines("a", voice: 0, count: 8, seconds: 3, from: 0) + lines("b", voice: 0, count: 8, seconds: 3, from: 30_000)
        XCTAssertEqual(VoiceGrouping.group(input).speakerCount, 1)
    }

    func testASmallVoiceFoldsIntoTheNearestBiggerOne() {
        let big = lines("a", voice: 0, count: 8, seconds: 3, from: 0) + lines("b", voice: 4, count: 8, seconds: 3, from: 30_000)
        let few = lines("c", voice: 4, count: 3, seconds: 2, from: 60_000)  // 6 s over 3 lines
        var g = VoiceGrouping.group(big + few)
        XCTAssertEqual(g.speakerOfLine["c0"], g.speakerOfLine["b0"])
        let one = lines("d", voice: 0, count: 1, seconds: 9, from: 70_000)  // 9 s over 1 line
        g = VoiceGrouping.group(big + one)
        XCTAssertEqual(g.speakerOfLine["d0"], g.speakerOfLine["a0"])
    }

    func testAShortLineGoesToTheClosestVoiceAndATinyOneToItsNeighbour() {
        let base = lines("a", voice: 0, count: 8, seconds: 3, from: 0) + lines("b", voice: 4, count: 8, seconds: 3, from: 30_000)
        let mid = LinePrints(line: VoiceLine(id: "m", startMs: 100_000, endMs: 101_200), prints: [print(4)])
        let tiny = LinePrints(line: VoiceLine(id: "t", startMs: 1_000_000, endMs: 1_000_300), prints: [])
        let near = LinePrints(line: VoiceLine(id: "n", startMs: 49_800, endMs: 50_100), prints: [])
        let g = VoiceGrouping.group(base + [mid, tiny, near])
        XCTAssertEqual(g.speakerOfLine["m"], g.speakerOfLine["b0"])
        XCTAssertEqual(g.speakerOfLine["t"], g.speakerOfLine["m"])
        XCTAssertEqual(g.speakerOfLine["n"], g.speakerOfLine["b7"])
    }

    func testNoAnchorsStillGroupsAndNoUsedLinesGivesNothing() {
        let short = (0..<6).map { i in
            LinePrints(line: VoiceLine(id: "s\(i)", startMs: i * 2000, endMs: i * 2000 + 1000), prints: [print(0, jitter: i)])
        }
        XCTAssertEqual(VoiceGrouping.group(short).speakerOfLine.count, 6)
        let none = VoiceGrouping.group([LinePrints(line: VoiceLine(id: "x", startMs: 0, endMs: 300), prints: [])])
        XCTAssertEqual(none.speakerCount, 0)
        XCTAssertTrue(none.speakerOfLine.isEmpty)
    }

    func testNeverMoreThanTenVoices() {
        var input: [LinePrints] = []
        for v in 0..<8 { input += lines("v\(v)_", voice: v, count: 3, seconds: 4, from: v * 30_000) }
        XCTAssertLessThanOrEqual(VoiceGrouping.group(input).speakerCount, VoiceConstants.maxVoices)
    }

    func testSameInputSameResultWhateverTheOrder() {
        let input = lines("a", voice: 0, count: 6, seconds: 3, from: 0) + lines("b", voice: 3, count: 4, seconds: 3, from: 20_000)
        XCTAssertEqual(VoiceGrouping.group(input), VoiceGrouping.group(input))
        XCTAssertEqual(VoiceGrouping.group(input), VoiceGrouping.group(input.reversed()))
    }
}
