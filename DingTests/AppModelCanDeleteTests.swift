import XCTest
import DingCore
@testable import Ding

/// Deleting a meeting while its recorder run has not completed: the one recording, and an earlier one still finishing.
@MainActor
final class AppModelCanDeleteTests: IsolatedDefaultsTestCase {
    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done())
    }

    func testEarlierMeetingStillFinishingCannotBeDeletedUntilItCompletes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelCanDeleteTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let launcher = FakeRecorderLauncher()
        let speech = FakeSpeechTranscriber()
        let recorder = MeetingRecorder(launcher: launcher, root: root, speech: speech)
        let model = AppModel.test(recorder: recorder, meetings: MeetingsModel(store: MeetingStore(root: root)))

        recorder.start(event: .test("a", startingIn: -60))
        let earlier = try XCTUnwrap(recorder.current?.id)
        try await wait { speech.sessions.count == 2 }
        speech.sessions.forEach { $0.holdsFinish = true }
        recorder.stop()
        launcher.exit(0)
        recorder.start(event: .test("b", startingIn: -60))
        let newer = try XCTUnwrap(recorder.current?.id)
        try await wait { model.meetings.records.contains { $0.id == earlier } }

        XCTAssertFalse(model.canDelete(meetingID: earlier), "a meeting whose transcript is still finishing should not be deletable")
        XCTAssertFalse(model.canDelete(meetingID: newer), "the meeting recording should not be deletable")
        model.requestDelete(meetingID: earlier)
        XCTAssertNil(model.deleteConfirmationMeetingID, "requesting a delete of a finishing meeting should not ask")

        speech.sessions.forEach { $0.releaseFinish() }
        try await wait { model.canDelete(meetingID: earlier) }
        model.requestDelete(meetingID: earlier)
        XCTAssertEqual(model.deleteConfirmationMeetingID, earlier, "once the transcript is complete the meeting should be asked about")
    }
}
