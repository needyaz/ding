import XCTest
import SwiftUI
import DingCore
@testable import Ding

@MainActor
final class BlindVoiceCreditTests: IsolatedDefaultsTestCase {
    func testAboutShowsTheVoiceModelCredit() {
        let text = VoiceCredit.text
        for part in ["NVIDIA", "CC BY 4.0", "sherpa-onnx", "ONNX Runtime"] {
            XCTAssertTrue(text.contains(part), "Expected the credit to mention \(part), got: \(text)")
        }
        let host = NSHostingView(rootView: AboutSection())
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0, "Expected the About section to render")
    }
}
