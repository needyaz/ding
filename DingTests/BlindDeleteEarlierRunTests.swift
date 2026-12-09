import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindDeleteEarlierRunTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindDeleteEarlier-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testEarlierMeetingStillFinishingCannotBeDeletedWhileNextOneRecords() async throws {
        let speech = FakeSpeechTranscriber()
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let launcher = FakeRecorderLauncher()
        let recorder = MeetingRecorder(launcher: launcher, root: root, speech: speech)
        let model = AppModel.test(calendar: calendar, recorder: recorder, speech: speech,
                                  meetings: MeetingsModel(store: MeetingStore(root: root)))
        model.reload()

        func wait(_ what: String, _ done: () -> Bool) async {
            for _ in 0..<500 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(done(), "Expected \(what) within five seconds")
        }

        model.startRecording()
        await wait("first sessions") { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let firstID = try XCTUnwrap(model.recorder.current?.id)
        speech.sessions.forEach { $0.holdsFinish = true }
        model.stopRecording()
        launcher.exit(0)
        try await Task.sleep(for: .milliseconds(200))

        model.startRecording()
        await wait("second sessions") { speech.sessions.count == 4 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        await wait("first meeting in the list") { model.meetings.records.contains { $0.id == firstID } }
        XCTAssertNotEqual(model.recorder.current?.id, firstID, "Expected the second meeting to be the current one")

        XCTAssertFalse(model.canDelete(meetingID: firstID),
                       "Expected the earlier meeting, still finishing its transcription, to not be deletable")
        model.requestDelete(meetingID: firstID)
        XCTAssertNil(model.deleteConfirmationMeetingID,
                     "Expected no delete confirmation for a meeting whose transcription is still finishing")
        model.confirmDelete()
        XCTAssertTrue(model.meetings.records.contains { $0.id == firstID },
                      "Expected the earlier meeting to stay in the list")

        speech.sessions[0...1].forEach { $0.releaseFinish() }
        try await Task.sleep(for: .milliseconds(1500))

        XCTAssertTrue(model.canDelete(meetingID: firstID),
                      "Expected the earlier meeting to be deletable once its transcription completed")
        model.requestDelete(meetingID: firstID)
        XCTAssertEqual(model.deleteConfirmationMeetingID, firstID,
                       "Expected the finished earlier meeting to be accepted for deletion")
        model.confirmDelete()
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertFalse(model.meetings.records.contains { $0.id == firstID },
                       "Expected the deleted meeting to be gone from the list")
        XCTAssertFalse(MeetingStore(root: root).load().contains { $0.id == firstID },
                       "Expected the deleted meeting to be gone from disk")
    }
}
