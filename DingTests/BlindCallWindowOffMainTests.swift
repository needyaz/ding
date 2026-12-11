import XCTest
import DingCore
@testable import Ding

/// A reader whose read waits for a release, and notes where it ran.
@MainActor
private final class BlockingWindowReader: CallWindowReading {
    var isTrusted = true
    nonisolated let gate = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var ranOnMainThread = true
    nonisolated(unsafe) var wasReleased = false
    func requestAccess() {}
    nonisolated func read(service: MeetingService) -> CallWindowSnapshot? {
        ranOnMainThread = Thread.isMainThread
        wasReleased = gate.wait(timeout: .now() + 2) == .success
        return CallWindowSnapshot(participants: ["Ana", "Ben"], speaking: "Ana")
    }
}

@MainActor
final class BlindCallWindowOffMainTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindCallOffMain-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testTheMainActorStaysFreeWhileTheCallWindowIsBeingRead() async throws {
        let reader = BlockingWindowReader()
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let speech = FakeSpeechTranscriber()
        let launcher = FakeRecorderLauncher()
        let model = AppModel.test(calendar: calendar,
                                  recorder: MeetingRecorder(launcher: launcher, root: root, speech: speech), speech: speech,
                                  meetings: MeetingsModel(store: MeetingStore(root: root)), callWindow: reader)
        model.reload()
        model.startRecording()
        for _ in 0..<300 where speech.sessions.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(speech.sessions.count, 2, "Expected the recording to start")
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let id = try XCTUnwrap(model.recorder.current?.id)

        let reading = Task { @MainActor in await model.readCallWindow(atMs: 500) }
        // Other work on the main actor, which is what lets a blocked read go on.
        let other = Task { @MainActor in reader.gate.signal() }
        await other.value
        await reading.value

        XCTAssertFalse(reader.ranOnMainThread, "Expected the window to be read off the main thread")
        XCTAssertTrue(reader.wasReleased,
                      "Expected the main actor to run other work while the window was being read, but it was held until the read gave up")
        let readings = model.meetings.records.first { $0.id == id }?.callReadings
        XCTAssertEqual(readings?.first?.window.speaking, "Ana", "Expected the reading to be stored once the awaited call returned")

        model.stopRecording()
        launcher.exit(0)
    }
}
