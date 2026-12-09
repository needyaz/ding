import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindInertUnderTestsTests: XCTestCase {
    func testEnvironmentVariableDecidesWhetherTheProcessIsUnderTests() {
        XCTAssertTrue(LaunchEnvironment.isUnderTests(environment: ["XCTestConfigurationFilePath": "/tmp/x"]),
                      "Expected the test runner's variable to mean under tests, but it was reported as a normal launch")
        XCTAssertFalse(LaunchEnvironment.isUnderTests(environment: [:]),
                       "Expected an empty environment to be a normal launch, but it was reported as under tests")
        XCTAssertFalse(LaunchEnvironment.isUnderTests(environment: ["HOME": "/tmp"]),
                       "Expected an unrelated variable to be a normal launch, but it was reported as under tests")
    }

    func testInertCalendarIsDeniedAndEmpty() async {
        let calendar = InertCalendar()
        XCTAssertEqual(calendar.access, .denied, "Expected the inert calendar to report denied access")
        await calendar.requestAccess()
        XCTAssertEqual(calendar.access, .denied, "Expected access to stay denied after requestAccess")
        let now = Date()
        XCTAssertTrue(calendar.events(from: now, to: now.addingTimeInterval(86_400)).isEmpty,
                      "Expected no events from the inert calendar")
        XCTAssertTrue(calendar.accounts().isEmpty, "Expected no accounts from the inert calendar")
    }

    func testSharedModelUnderTestsUsesInertCalendarAndNotifier() {
        let model = AppModel.makeShared(underTests: true)
        XCTAssertTrue(model.calendar is InertCalendar,
                      "Expected the under-tests model to hold an InertCalendar, got \(type(of: model.calendar))")
        let scheduler = Mirror(reflecting: model).children.first { $0.label == "scheduler" }?.value as? Scheduler
        XCTAssertNotNil(scheduler, "Expected the model to hold a scheduler")
        if let scheduler {
            let notifier = Mirror(reflecting: scheduler).children.first { $0.label == "notifier" }?.value
            XCTAssertTrue(notifier is InertNotifier,
                          "Expected the scheduler to be built on an InertNotifier, got \(String(describing: notifier))")
        }
    }

    func testSharedModelOutsideTestsReturnsTheModelMakeRealGave() {
        let standIn = AppModel.test()
        var calls = 0
        let model = AppModel.makeShared(underTests: false, makeReal: {
            calls += 1
            return standIn
        })
        XCTAssertEqual(calls, 1, "Expected a normal launch to ask makeReal for the model once, but it asked \(calls) times")
        XCTAssertTrue(model === standIn,
                      "Expected a normal launch to return exactly the model makeReal gave, but it returned another one")
    }

    func testSharedModelUnderTestsNeverCallsMakeReal() {
        var called = false
        let model = AppModel.makeShared(underTests: true, makeReal: {
            called = true
            return AppModel.test()
        })
        XCTAssertFalse(called, "Expected makeReal not to be called under tests, but it was")
        XCTAssertTrue(model.calendar is InertCalendar,
                      "Expected the under-tests model to hold an InertCalendar, got \(type(of: model.calendar))")
    }

    // MARK: source scan

    private func dingSources() throws -> [(name: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("Ding")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }.sorted()
        XCTAssertFalse(names.isEmpty, "Expected to find Swift sources in \(dir.path)")
        return try names.map { ($0, try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)) }
    }

}
