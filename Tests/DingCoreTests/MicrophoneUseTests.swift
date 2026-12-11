import XCTest
@testable import DingCore

final class MicrophoneUseTests: DingCoreTestCase {
    func testNamedDictationAppsAreListed() {
        for id in ["com.superduper.superwhisper", "com.electron.wispr-flow",
                   "com.goodsnooze.MacWhisper", "com.prakashjoshipax.VoiceInk"] {
            XCTAssertTrue(MicrophoneUse.dictationBundleIDs.contains(id), id)
        }
    }
}
