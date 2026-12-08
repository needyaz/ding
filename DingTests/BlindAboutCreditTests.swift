import XCTest
import SwiftUI
import DingCore
@testable import Ding

@MainActor
final class BlindAboutCreditTests: XCTestCase {
    private func height(of credit: String) -> CGFloat {
        let host = NSHostingView(rootView: AboutSection(credit: credit).frame(width: 480))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 600)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testAboutShowsTheGivenCredit() {
        let long = Array(repeating: "Voice model credit line", count: 12).joined(separator: "\n")
        XCTAssertGreaterThan(height(of: long), height(of: "") + 40,
                             "Expected a many-line credit to make the About section taller than an empty one, but the heights were not different")
    }

    func testAboutDefaultsToTheVoiceCredit() {
        XCTAssertEqual(AboutSection().credit, VoiceCredit.text,
                       "Expected AboutSection() to default its credit to VoiceCredit.text, but it differed")
    }

    func testVoiceFilesAreInVoicesSubdirectoryOnly() {
        let bundle = Bundle(for: Self.self)
        XCTAssertNotNil(bundle.url(forResource: "CREDITS", withExtension: "txt", subdirectory: "Voices"),
                        "Expected CREDITS.txt under the Voices subdirectory of the test bundle, but it was missing")
        XCTAssertNil(bundle.url(forResource: "CREDITS", withExtension: "txt"),
                     "Expected no CREDITS.txt at the top level of the test bundle resources, but one was found")
    }
}
