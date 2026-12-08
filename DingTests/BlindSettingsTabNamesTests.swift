import XCTest
import SwiftUI
import AppKit
@testable import Ding

@MainActor
final class BlindSettingsTabNamesTests: XCTestCase {
    private let expected = ["General", "Calendars", "Meetings", "Notifications", "Shortcuts", "AI Access", "Voices", "Notes"]

    func testTabBarFitsInContentWidthAndNamesAreUnchanged() {
        XCTAssertEqual(SettingsTab.allCases.map(\.title), expected, "Tab names and order should be unchanged.")
        XCTAssertGreaterThan(SettingsView.tabBarWidth, 0, "The tab bar should report a measured width for all eight names.")
        XCTAssertGreaterThan(SettingsView.contentWidth, 0, "The settings content should have a positive width.")
        XCTAssertLessThanOrEqual(SettingsView.tabBarWidth, SettingsView.contentWidth,
                                 "The tab bar needs \(SettingsView.tabBarWidth) points but the content is only \(SettingsView.contentWidth) wide, so names would be cut short.")
    }

    func testWidthIsTheSameWhicheverTabIsSelected() {
        XCTAssertGreaterThan(SettingsView.contentWidth, 0, "The settings content should have a positive width.")
        var widths: [CGFloat] = []
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: SettingsView(model: AppModel.shared, initialTab: tab))
            host.view.layoutSubtreeIfNeeded()
            widths.append(host.view.fittingSize.width)
            XCTAssertGreaterThanOrEqual(host.view.fittingSize.width, SettingsView.contentWidth,
                                        "With \(tab.title) selected the view should be at least the content width wide.")
        }
        XCTAssertEqual(Set(widths).count, 1, "The width should not change with the selected tab, got \(widths).")
        XCTAssertLessThanOrEqual(SettingsView.tabBarWidth, SettingsView.contentWidth,
                                 "The tab bar should fit inside the content width for every selected tab.")
    }

    func testWindowStaysWideEnoughEveryTimeItOpens() {
        let controller = SettingsWindowController(activate: {})
        var shown: [NSWindow] = []
        controller.show { shown.append($0) }
        controller.show { shown.append($0) }
        XCTAssertEqual(shown.count, 2)
        for window in shown {
            window.contentView?.layoutSubtreeIfNeeded()
            let width = window.contentView?.frame.width ?? 0
            XCTAssertGreaterThan(SettingsView.contentWidth, 0, "The settings content should have a positive width.")
            XCTAssertGreaterThanOrEqual(width, SettingsView.contentWidth,
                                        "The window content is \(width) wide, narrower than the content width \(SettingsView.contentWidth).")
            XCTAssertLessThanOrEqual(SettingsView.tabBarWidth, width,
                                     "The tab bar needs \(SettingsView.tabBarWidth) but the window content is \(width) wide.")
            XCTAssertGreaterThan(SettingsView.tabBarWidth, 0, "The tab bar should report a measured width.")
        }
    }
}
