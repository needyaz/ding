import XCTest
import SwiftUI
import DingCore
@testable import Ding

@MainActor
private final class SettingFakeWindow: CallWindowReading {
    var isTrusted = false
    var requests = 0
    func requestAccess() { requests += 1 }
    func read(service: MeetingService) -> CallWindowSnapshot? { nil }
}

@MainActor
final class BlindCallNamesSettingTests: IsolatedDefaultsTestCase {
    func testTheSettingShowsOnlyWhereThereIsACallWindowReader() {
        XCTAssertFalse(NotesTab().showsCallNames, "Expected no 'Names from the call window' setting without a reader")
        XCTAssertTrue(NotesTab(callWindow: SettingFakeWindow()).showsCallNames,
                      "Expected the setting to show when the app has a call window reader")
        XCTAssertEqual(NotesTab.callNamesLabel, "Names from the call window")
    }

    func testAModelWithoutAReaderHasNoCallWindowAndTheTabBuilds() {
        let model = AppModel.test()
        XCTAssertNil(model.callWindow, "Expected no call window reader under tests unless one is passed")
        let host = NSHostingView(rootView: NotesTab(callWindow: SettingFakeWindow()))
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
        XCTAssertTrue(NotesTab(callWindow: SettingFakeWindow()).showsCallNames, "Expected the setting to show with a reader")
    }
}
