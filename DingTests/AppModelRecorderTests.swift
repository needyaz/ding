import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// The record button, reached the way a user reaches it: the menu view over a model with events.
@MainActor
final class AppModelRecorderTests: IsolatedDefaultsTestCase {
    func testTestModelsGetARecorderThatTouchesNothingReal() {
        let model = AppModel(calendar: FakeCalendar(), notifier: FakeNotifier())
        XCTAssertTrue(model.recorder.launcher is InertRecorderLauncher)
        XCTAssertNil(model.recorder.meetingsFolder)
    }

    private func model(events: [DingEvent]) -> AppModel {
        let calendar = FakeCalendar()
        calendar.stubEvents = events
        calendar.access = .granted
        let model = AppModel.test(calendar: calendar)
        model.reload()
        return model
    }

    func testTestModelsUseTheFakeLauncher() {
        XCTAssertTrue(AppModel.test().recorder.launcher is FakeRecorderLauncher)
    }

    func testTargetFollowsTheLoadedEvents() {
        XCTAssertNil(model(events: []).recordingTarget)
        XCTAssertEqual(model(events: [.test("now", startingIn: -60)]).recordingTarget?.id, "now")
        XCTAssertNil(model(events: [.test("later", startingIn: 3600)]).recordingTarget)
    }

    func testStartAndStopRecordingDriveTheRecorder() throws {
        let model = model(events: [.test("now", startingIn: -60)])
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.startRecording()
        XCTAssertEqual(fake.launches.count, 1)
        model.stopRecording()
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    func testMenuBuildsInEachPhase() throws {
        let model = model(events: [.test("now", startingIn: -60)])
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        func render() {
            let host = NSHostingView(rootView: MenuContentView(model: model))
            host.frame = NSRect(x: 0, y: 0, width: 340, height: 600)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
        render()
        model.startRecording()
        render()
        fake.emitLine("{\"t\":\"warn\",\"code\":\"no-system-audio\"}")
        render()
        model.stopRecording()
        render()
        fake.exit(0)
        render()
    }
}
