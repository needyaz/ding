import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// The voice model's credit under Settings.
@MainActor
final class VoiceViewTests: IsolatedDefaultsTestCase {
    func testCreditNamesTheModelAndTheLibraries() {
        for word in ["NVIDIA", "CC BY 4.0", "sherpa-onnx", "ONNX Runtime"] {
            XCTAssertTrue(VoiceCredit.text.contains(word), word)
        }
    }

    func testAboutRendersTheCredit() {
        let host = NSHostingView(rootView: AboutSection())
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }
}
