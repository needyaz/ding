import SwiftUI
import XCTest
@testable import Ding

@MainActor
final class BlindAssistantsTabTests: IsolatedDefaultsTestCase {

    func testTheTabBuildsWithNoRecordedMeetings() {
        let host = NSHostingView(rootView: AssistantsTab(helperPath: nil, copy: { _ in }))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0, "Expected the tab to render")
    }

    func testTheSwitchIsOffByDefaultAndReadByThePermissions() {
        XCTAssertFalse(suite.bool(forKey: Pref.controlReadRecordings), "Expected the switch off in fresh defaults")
        XCTAssertFalse(Pref.controlPermissions.canReadRecordings, "Expected no recordings permission by default")
        suite.set(true, forKey: Pref.controlReadRecordings)
        XCTAssertTrue(Pref.controlPermissions.canReadRecordings, "Expected the permission after the switch is set")
    }

}
