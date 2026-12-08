import XCTest
@testable import Ding

final class BlindAudioCaptureUsageTextTests: XCTestCase {
    func testAppAsksForSystemAudioWithTheNewUsageText() {
        let expected = "Ding captures all the sound your Mac plays while you transcribe a meeting, including other apps, so it can write down what others say. Nothing leaves your Mac."
        let actual = Bundle(for: MeetingRecorder.self).object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") as? String
        XCTAssertEqual(actual, expected, "Expected the app's NSAudioCaptureUsageDescription to be the new text, but it was: \(actual ?? "missing")")
    }
}
