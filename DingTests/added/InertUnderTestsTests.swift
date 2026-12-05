import XCTest
@testable import Ding

/// Under tests the app builds no real calendar store or notification scheduler.
@MainActor
final class InertUnderTestsTests: XCTestCase {
    private static let forbidden = [
        "EKEventStore(", "UNUserNotificationCenter.current", "SMAppService",
        "CNContactStore", "NSAppleScript", "NSAppleEventDescriptor", "URLSession",
    ]
    private static let exempt: Set<String> = ["EventKitStore.swift", "Notifications.swift", "LaunchAtLogin.swift"]

    private func sources() throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Ding")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".swift") }
        var result: [String: String] = [:]
        for name in names {
            result[name] = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        }
        XCTAssertFalse(result.isEmpty)
        return result
    }

    func testEnvironmentVariableDecidesUnderTests() {
        XCTAssertTrue(LaunchEnvironment.isUnderTests(environment: ["XCTestConfigurationFilePath": "/tmp/x"]))
        XCTAssertFalse(LaunchEnvironment.isUnderTests(environment: [:]))
        XCTAssertFalse(LaunchEnvironment.isUnderTests(environment: ["HOME": "/tmp"]))
    }

    func testInertCalendarDoesNothing() async {
        let calendar = InertCalendar()
        XCTAssertEqual(calendar.access, .denied)
        await calendar.requestAccess()
        XCTAssertTrue(calendar.events(from: Date(), to: Date().addingTimeInterval(3600)).isEmpty)
        XCTAssertTrue(calendar.accounts().isEmpty)
    }

    func testSharedModelUnderTestsUsesStandIns() {
        let model = AppModel.makeShared(underTests: true)
        XCTAssertTrue(model.calendar is InertCalendar)
        let scheduler = Mirror(reflecting: model).children.first { $0.label == "scheduler" }?.value as? Scheduler
        XCTAssertNotNil(scheduler)
        let notifier = scheduler.flatMap { Mirror(reflecting: $0).children.first { $0.label == "notifier" }?.value }
        XCTAssertTrue(notifier is InertNotifier)
    }

    func testNormalLaunchReturnsWhatMakeRealGives() {
        let stand = AppModel.test()
        XCTAssertTrue(AppModel.makeShared(underTests: false, makeReal: { stand }) === stand)
    }

    func testUnderTestsNeverCallsMakeReal() {
        var called = false
        _ = AppModel.makeShared(underTests: true, makeReal: { called = true; return AppModel.test() })
        XCTAssertFalse(called)
    }

    func testSystemObjectsAreMadeOnlyInTheirOwnFiles() throws {
        for (name, text) in try sources() where !Self.exempt.contains(name) {
            for word in Self.forbidden {
                XCTAssertFalse(text.contains(word), "\(name) mentions \(word)")
            }
        }
    }

    func testAppFileReachesTheModelOnlyThroughShared() throws {
        let text = try XCTUnwrap(sources()["DingApp.swift"])
        for word in ["AppModel()", "CalendarStore()", "UserNotificationScheduler()"] {
            XCTAssertFalse(text.contains(word), "DingApp.swift mentions \(word)")
        }
    }

    func testModelBuildsRealObjectsOnlyInItsDefaults() throws {
        let text = try XCTUnwrap(sources()["AppModel.swift"])
        let allowed = [
            "self.calendar = calendar ?? CalendarStore()",
            "self.scheduler = Scheduler(notifier: notifier ?? UserNotificationScheduler())",
        ]
        var rest = text
        for line in allowed { rest = rest.replacingOccurrences(of: line, with: "") }
        XCTAssertFalse(rest.contains("CalendarStore()"))
        XCTAssertFalse(rest.contains("UserNotificationScheduler()"))
    }
}
