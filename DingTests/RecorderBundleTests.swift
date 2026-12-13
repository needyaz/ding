import XCTest

/// What the built app carries for recording: both usage texts and the embedded helper. Starts nothing.
final class RecorderBundleTests: XCTestCase {
    func testInfoPlistCarriesBothUsageTexts() {
        for key in ["NSMicrophoneUsageDescription", "NSAudioCaptureUsageDescription"] {
            let text = BuiltApp.bundle?.object(forInfoDictionaryKey: key) as? String
            XCTAssertFalse(text?.isEmpty ?? true, "\(key) is missing")
            XCTAssertTrue(text?.contains("Ding") ?? false, "\(key) should name Ding")
        }
    }

    func testRecorderHelperIsEmbeddedAndExecutable() {
        let helper = BuiltApp.url?.appendingPathComponent("Contents/Helpers/ding-recorder")
        XCTAssertTrue(helper.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false, helper?.path ?? "no built app next to the tests")
    }
}
