import XCTest
@testable import DingCore

final class VoiceWindowPlanTests: DingCoreTestCase {
    func testAShortLineGetsNoWindow() {
        XCTAssertTrue(VoiceWindows.plan(lines: [VoiceLine(id: "a", startMs: 0, endMs: 400)]).isEmpty)
    }

    func testALineUnderAWindowGetsOneCoveringIt() {
        let plan = VoiceWindows.plan(lines: [VoiceLine(id: "a", startMs: 5000, endMs: 6000)])
        XCTAssertEqual(plan, [VoiceWindow(lineID: "a", startMs: 5000, endMs: 6000)])
    }

    func testALongLineGetsWindowsEveryHop() {
        let plan = VoiceWindows.plan(lines: [VoiceLine(id: "a", startMs: 10_000, endMs: 13_000)])
        XCTAssertEqual(plan.map(\.startMs), [10_000, 10_750, 11_500])
        XCTAssertTrue(plan.allSatisfy { $0.endMs - $0.startMs == 1500 && $0.endMs <= 13_000 })
    }

    func testWindowsNeverCrossIntoTheNextLine() {
        let lines = [VoiceLine(id: "a", startMs: 0, endMs: 2900), VoiceLine(id: "b", startMs: 2900, endMs: 5000)]
        for window in VoiceWindows.plan(lines: lines) {
            let line = lines.first { $0.id == window.lineID }!
            XCTAssertGreaterThanOrEqual(window.startMs, line.startMs)
            XCTAssertLessThanOrEqual(window.endMs, line.endMs)
        }
    }

    func testConstantsAreTheOnesTheMethodNames() {
        XCTAssertEqual([VoiceConstants.windowMs, VoiceConstants.hopMs, VoiceConstants.anchorMs, VoiceConstants.minUsedLineMs,
                        VoiceConstants.minVoiceMs, VoiceConstants.minVoiceLines, VoiceConstants.maxVoices],
                       [1500, 750, 2000, 500, 8000, 2, 10])
        XCTAssertEqual(VoiceConstants.pruningLevels, [0.02, 0.05, 0.08, 0.11, 0.14, 0.17, 0.2])
        XCTAssertEqual(VoiceConstants.mergeSimilarity, 0.7)
    }

    func testCaptionsAndLabels() {
        XCTAssertEqual(SpeakerLabel.text(forNumber: 1), "Speaker 1")
        XCTAssertEqual(SpeakerLabel.text(forNumber: 10), "Speaker 10")
        XCTAssertNil(VoiceStatusCaption.text(for: .idle))
        XCTAssertEqual(VoiceStatusCaption.text(for: .working), "Telling voices apart…")
        XCTAssertEqual(VoiceStatusCaption.text(for: .failed), "Ding could not tell the voices apart.")
    }
}
