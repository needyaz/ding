import XCTest
import DingCore
@testable import Ding

@MainActor
final class CheckWhoSpokeTests: IsolatedDefaultsTestCase {
    func testTitles() {
        XCTAssertEqual(CheckWhoSpoke.allCases.map(\.title), ["Off", "Only when unsure", "After every meeting"])
    }

    func testDefaultAndChange() {
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .onlyWhenUnsure)
        Pref.defaults.set(CheckWhoSpoke.afterEveryMeeting.rawValue, forKey: Pref.checkWhoSpoke)
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .afterEveryMeeting)
    }

    func testSettingIsStoredByItsRawValue() {
        Pref.checkWhoSpokeSetting = .off
        XCTAssertEqual(Pref.defaults.string(forKey: Pref.checkWhoSpoke), "off")
        XCTAssertEqual(Pref.checkWhoSpokeSetting, .off)
    }
}
