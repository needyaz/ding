#if DEBUG
import AppKit
import SwiftUI
import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindScreenshotMeetingNotesTests: XCTestCase {
    func testScenesAreTheSixPresentOnesThenMeetingNotes() {
        let names = ScreenshotScene.all(model: ScreenshotMode.makeModel()).map(\.name)
        XCTAssertEqual(names, ["01_menu-bar", "02_meetings", "03_full-screen", "04_notifications", "05_calendars",
                               "06_ai-access", "07_meeting-notes"], "expected the six present scenes then 07_meeting-notes, got \(names)")
    }

    func testScreenshotModelOpensTheFixtureMeetingWithYouAndTwoNamedOthers() throws {
        let model = ScreenshotMode.makeModel()
        XCTAssertEqual(model.meetings.records, [ScreenshotFixtures.recordedMeeting], "expected exactly the fixture meeting in the model")
        XCTAssertEqual(model.meetings.selectedID, ScreenshotFixtures.recordedMeeting.id, "expected the fixture meeting to be open")
        XCTAssertFalse(ScreenshotFixtures.recordedMeeting.id.isEmpty, "expected the fixture meeting to have an id")
        XCTAssertEqual(model.access, .granted)
        XCTAssertFalse(model.startsControlServer)

        let lines = model.meetings.content().transcriptLines
        XCTAssertFalse(lines.isEmpty, "expected transcript lines to show, got none")
        XCTAssertTrue(lines.contains { $0.speaker.isMe }, "expected at least one line marked You")
        let others = Set(lines.filter { !$0.speaker.isMe }.compactMap { $0.speaker.name })
        XCTAssertGreaterThanOrEqual(others.count, 2, "expected lines from two other named people, got \(others)")
        XCTAssertTrue(lines.filter { !$0.speaker.isMe }.allSatisfy { $0.speaker.name != nil && !$0.speaker.isGuess },
                      "expected every other voice to carry a plain name")
    }

    func testScreenshotModelTouchesNothingReal() {
        let model = ScreenshotMode.makeModel()
        XCTAssertNil(model.recorder.current, "expected no recording in progress")
        XCTAssertFalse(model.voiceMemory.store is FileVoiceStore, "expected the voice memory not to read the app's container")
        XCTAssertTrue(model.voiceMemory.library.voices.isEmpty, "expected no remembered voices")
        XCTAssertEqual(model.meetings.records.count, 1, "expected only the fixture meeting, not stored transcripts")
    }

    func testMeetingNotesSceneRendersAPNG() {
        let model = ScreenshotMode.makeModel()
        let scene = ScreenshotScene.all(model: model).first { $0.name == "07_meeting-notes" }
        XCTAssertNotNil(scene, "expected a scene named 07_meeting-notes")
        guard let scene else { return }
        let data = ScreenshotMode.render(scene.view)
        XCTAssertNotNil(data, "expected the scene to render")
        XCTAssertEqual(Array((data ?? Data()).prefix(4)), [0x89, 0x50, 0x4E, 0x47], "expected PNG data")
    }
}
#endif
