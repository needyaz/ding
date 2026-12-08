import SwiftUI
import XCTest
@testable import Ding

@MainActor
final class BlindAssistantsTabTests: IsolatedDefaultsTestCase {
    func testTheThirdSwitchHasItsTitleAndCaption() {
        XCTAssertEqual(AssistantsTab.recordingsTitle, "Let AI assistants read my recorded meetings")
        XCTAssertEqual(AssistantsTab.recordingsCaption,
                       "An assistant can list your recorded meetings and read their details and transcripts, including who was invited and who said what.")
    }

    func testTheFooterIsTheNewWording() {
        XCTAssertEqual(AssistantsTab.allowFooter,
                       "Assistants never see notes, locations or meeting links, and can't change your calendar. They see attendees and transcripts only of recorded meetings, and only if you allow it.")
    }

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

    func testTheTabIsStillCalledAIAccess() {
        XCTAssertEqual(SettingsTab.aiAccess.title, "AI Access")
    }
}
