import XCTest

/// What the built app carries for recording: both usage texts and the embedded helper. Starts nothing.
final class RecorderBundleTests: XCTestCase {
    func testInfoPlistCarriesBothUsageTexts() {
        for key in ["NSMicrophoneUsageDescription", "NSAudioCaptureUsageDescription"] {
            let text = Bundle.main.object(forInfoDictionaryKey: key) as? String
            XCTAssertFalse(text?.isEmpty ?? true, "\(key) is missing")
            XCTAssertTrue(text?.contains("Ding") ?? false, "\(key) should name Ding")
        }
    }

    func testRecorderHelperIsEmbeddedAndExecutable() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ding-recorder")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helper.path), helper.path)
    }
}
