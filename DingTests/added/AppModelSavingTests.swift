import XCTest
import DingCore
@testable import Ding

@MainActor
final class AppModelSavingTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!
    private var fake: FakeRecorderLauncher!
    private var speech: FakeSpeechTranscriber!
    private var model: AppModel!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SavingTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    /// A model whose recorder keeps its audio and meetings under this test's folder.
    private func makeModel() {
        fake = FakeRecorderLauncher()
        speech = FakeSpeechTranscriber()
        let recorder = MeetingRecorder(launcher: fake, root: root, speech: speech)
        model = AppModel.test(recorder: recorder, speech: speech, meetings: MeetingsModel(store: MeetingStore(root: root)))
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    private func line(_ ms: Int, _ text: String) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: ms + 500, track: .me, text: text)
    }

    private func savedLines(_ id: String) -> [String] {
        MeetingStore(root: root).load().first { $0.id == id }?.lines.map(\.text) ?? []
    }

    func testAnEarlierRecordingFinishingLateKeepsTheNewerTranscriptSaveWaiting() async throws {
        makeModel()
        let earlier = DingEvent.test("earlier", startingIn: -60)
        let newer = DingEvent.test("newer", startingIn: -30)
        model.events = [earlier]
        model.startRecording()
        try await wait("earlier sessions") { speech.sessions.count == 2 }
        speech.sessions.forEach { $0.holdsFinish = true }
        model.stopRecording()
        fake.exit(0)

        model.events = [earlier, newer]
        model.startRecording()
        try await wait("newer sessions") { speech.sessions.count == 4 }
        let newerID = try XCTUnwrap(model.recorder.current?.id)
        let mine = speech.sessions[2]
        mine.say([line(0, "first words")])
        mine.say([line(600, "latest words")])
        try await Task.sleep(for: .milliseconds(50))

        // The earlier recording's transcript finishes now, while the newer transcript's save is waiting.
        speech.sessions.forEach { $0.releaseFinish() }
        try await wait("earlier recording final") {
            model.meetings.records.contains { $0.eventID == "earlier" && $0.isFinal }
        }
        try await wait("newer lines saved") { savedLines(newerID).contains("latest words") }
    }
}
