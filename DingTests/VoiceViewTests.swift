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
        let long = String(repeating: "NVIDIA TitaNet, sherpa-onnx and ONNX Runtime. ", count: 12)
        XCTAssertGreaterThan(aboutHeight(credit: long), aboutHeight(credit: ""))
        XCTAssertGreaterThan(aboutHeight(credit: long), aboutHeight(credit: "x"))
    }

    private func aboutHeight(credit: String) -> CGFloat {
        let host = NSHostingView(rootView: AboutSection(credit: credit).frame(width: 480))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 600)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }
}
