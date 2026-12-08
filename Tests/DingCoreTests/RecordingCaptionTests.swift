import XCTest
@testable import DingCore

final class RecordingCaptionTests: DingCoreTestCase {
    private var now: Date { date(2026, 11, 3, 10, 0) }
    private var target: DingEvent { event("Standup", now) }

    private func make(_ phase: RecorderPhase, target: DingEvent? = nil, warnings: Set<RecorderWarning> = [],
                      availability: RecorderAvailability = .available) -> RecordingControlContent {
        RecordingControlContent.make(availability: availability, target: target, phase: phase, warnings: warnings, now: now)
    }

    func testUnavailable() {
        let content = make(.idle, target: target, availability: .needsAppleSilicon)
        XCTAssertEqual(content, RecordingControlContent(action: .none, buttonTitle: nil, caption: "Meeting notes need a Mac with Apple silicon."))
    }

    func testIdle() {
        XCTAssertEqual(make(.idle, target: target), RecordingControlContent(action: .record, buttonTitle: "Transcribe this meeting", caption: "Standup"))
        XCTAssertEqual(make(.idle), RecordingControlContent(action: .none, buttonTitle: nil, caption: "Transcribing is available while a meeting is on."))
    }

    func testStartingAndStopping() {
        XCTAssertEqual(make(.starting, target: target).caption, "Starting to transcribe…")
        XCTAssertEqual(make(.stopping, target: target).caption, "Finishing…")
        XCTAssertEqual(make(.stopping, target: target).action, RecordingAction.none)
    }

    func testRecordingClockAndWarnings() {
        XCTAssertEqual(make(.recording(since: now.addingTimeInterval(-5))).caption, "Transcribing 0:05")
        XCTAssertEqual(make(.recording(since: now.addingTimeInterval(-5))).buttonTitle, "Stop transcribing")
        XCTAssertEqual(make(.recording(since: now.addingTimeInterval(-3723))).caption, "Transcribing 1:02:03")
        XCTAssertEqual(make(.recording(since: now), warnings: [.noSystemAudio]).caption, "Transcribing 0:00 · The call's sound is not being captured")
        XCTAssertEqual(make(.recording(since: now), warnings: [.micRefused, .noMic]).caption, "Transcribing 0:00 · Ding may not use the microphone")
        XCTAssertEqual(make(.recording(since: now), warnings: [.noMic]).caption, "Transcribing 0:00 · No microphone found")
    }

    func testFailures() {
        XCTAssertEqual(make(.failed(.microphoneDenied), target: target),
                       RecordingControlContent(action: .record, buttonTitle: "Transcribe this meeting",
                                               caption: "Allow Ding to use the microphone in System Settings, then try again."))
        XCTAssertEqual(make(.failed(.couldNotStart), target: target).caption, "Ding could not start transcribing.")
        let none = make(.failed(.endedUnexpectedly))
        XCTAssertEqual(none.action, RecordingAction.none)
        XCTAssertNil(none.buttonTitle)
        XCTAssertEqual(none.caption, "Transcribing stopped unexpectedly. Its audio was deleted.")
    }
}
