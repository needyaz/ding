import SwiftUI
import XCTest
@testable import Ding

@MainActor
final class BlindAssistantsTabTests: IsolatedDefaultsTestCase {
    func testTheThirdSwitchHasTheRequestedTitleAndCaption() {
        XCTAssertEqual(AssistantsTab.recordingsTitle, "Let AI assistants read my recorded meetings")
        XCTAssertEqual(AssistantsTab.recordingsCaption,
                       "An assistant can list your recorded meetings and read their details and transcripts, including who was invited and who said what.")
        let host = NSHostingView(rootView: AssistantsTab(helperPath: nil, copy: { _ in }))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 640)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0, "the tab should build with no recorded meetings")
    }

    func testTheSwitchIsOffByDefaultAndReadsBackThroughPermissions() {
        XCTAssertFalse(Pref.defaults.bool(forKey: Pref.controlReadRecordings), "off in fresh defaults")
        XCTAssertFalse(Pref.controlPermissions.canReadRecordings, "permissions should say recordings are off by default")
        Pref.defaults.set(true, forKey: Pref.controlReadRecordings)
        XCTAssertTrue(Pref.controlPermissions.canReadRecordings, "after turning it on, permissions should allow reading recordings")
        XCTAssertFalse(Pref.controlPermissions.canReadSchedule, "the schedule switch is separate")
    }

    func testTheFooterIsTheNewText() {
        XCTAssertEqual(AssistantsTab.allowFooter,
                       "Assistants never see notes, locations or meeting links, and can't change your calendar. They see attendees and transcripts only of recorded meetings, and only if you allow it.")
    }

    func testTheTabIsStillCalledAIAccess() {
        XCTAssertEqual(SettingsTab.aiAccess.title, "AI Access")
    }
}
