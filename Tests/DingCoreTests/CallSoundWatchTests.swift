import XCTest
@testable import DingCore

final class CallSoundWatchTests: XCTestCase {
    private func chunk(_ track: RecorderTrack, second: Int, sound: Bool) -> PcmChunk {
        PcmChunk(track: track, startMs: second * 1000, samples: Array(repeating: sound ? 0.5 : 0, count: 16000))
    }

    func testNeverEndedWhenTheOtherSideWasNeverHeard() {
        var watch = CallSoundWatch()
        for second in 0..<400 { watch.feed(chunk(.them, second: second, sound: false)) }
        XCTAssertFalse(watch.callHasEnded)
    }

    func testEndsAfterThreeMinutesOfSilenceFollowingSound() {
        var watch = CallSoundWatch()
        watch.feed(chunk(.them, second: 0, sound: true))
        for second in 1..<180 { watch.feed(chunk(.them, second: second, sound: false)) }
        XCTAssertFalse(watch.callHasEnded)
        watch.feed(chunk(.them, second: 180, sound: false))
        XCTAssertTrue(watch.callHasEnded)
    }

    func testSoundFromTheOtherSideStartsTheCountOver() {
        var watch = CallSoundWatch()
        watch.feed(chunk(.them, second: 0, sound: true))
        for second in 1..<150 { watch.feed(chunk(.me, second: second, sound: true)) }
        watch.feed(chunk(.them, second: 150, sound: true))
        for second in 151..<330 { watch.feed(chunk(.me, second: second, sound: false)) }
        XCTAssertFalse(watch.callHasEnded)
        watch.feed(chunk(.me, second: 330, sound: false))
        XCTAssertTrue(watch.callHasEnded)
    }
}
