#if DEBUG
import AppKit
import SwiftUI
import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindScreenshotMeetingNotesTests: XCTestCase {

    func testMeetingNotesSceneRendersAPNG() {
        let model = ScreenshotMode.makeModel()
        let scene = ScreenshotScene.all(model: model).first { $0.name == "07_meeting-notes" }
        XCTAssertNotNil(scene, "expected a scene named 07_meeting-notes")
        guard let scene else { return }
        let data = ScreenshotMode.render(scene.view)
        XCTAssertNotNil(data, "expected the scene to render")
        XCTAssertEqual(Array((data ?? Data()).prefix(4)), [0x89, 0x50, 0x4E, 0x47], "expected PNG data")
    }
}
#endif
