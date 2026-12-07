import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindTestModelRecorderTests: XCTestCase {
    func testModelWithoutRecorderGetsInertLauncherAndNoFolder() {
        let model = AppModel(calendar: FakeCalendar(), notifier: FakeNotifier())
        XCTAssertTrue(model.recorder.launcher is InertRecorderLauncher,
                      "Expected the default recorder under tests to use the inert launcher, got \(type(of: model.recorder.launcher))")
        XCTAssertNil(model.recorder.meetingsFolder,
                     "Expected the default recorder under tests to have no meetings folder, but it had one")
    }

    func testInertLauncherStartsNothingAndNeverCallsBack() throws {
        let launcher = InertRecorderLauncher()
        var called = false
        let process = try launcher.launch(
            arguments: ["x"],
            onOutput: { _ in called = true },
            onError: { _ in called = true },
            onExit: { _ in called = true })
        process.send("stop")
        process.terminate()
        XCTAssertFalse(called, "Expected the inert launcher never to call back, but a callback ran")
    }
}
