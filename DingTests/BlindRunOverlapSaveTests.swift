import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindRunOverlapSaveTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindOverlapSave-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testLateFinishOfEarlierRunDoesNotDropTheNewRunsPendingSave() async throws {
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
        speech.sessions.forEach { $0.holdsFinish = true }
        model.stopRecording()
        launcher.exit(0)
        try await Task.sleep(for: .milliseconds(200))

        model.startRecording()
        await wait("second sessions") { speech.sessions.count == 4 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let id = try XCTUnwrap(model.recorder.current?.id)
        let live = speech.sessions[2]
        live.say([TranscriptLine(startMs: 0, endMs: 100, track: live.track, text: "early")])
        try await Task.sleep(for: .milliseconds(100))
        live.say([TranscriptLine(startMs: 200, endMs: 300, track: live.track, text: "late")])
        try await Task.sleep(for: .milliseconds(100))

        speech.sessions[0...1].forEach { $0.releaseFinish() }
        try await Task.sleep(for: .milliseconds(2000))

        let saved = MeetingStore(root: root).load().first { $0.id == id }
        XCTAssertEqual(saved?.lines.map(\.text), ["early", "late"],
                       "Expected the second run's latest lines on disk within the save interval after the first run finished")
    }
}
