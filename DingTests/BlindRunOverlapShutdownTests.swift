import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindRunOverlapShutdownTests: XCTestCase {
    private var root: URL!
    private var launcher: FakeRecorderLauncher!
    private var speech: FakeSpeechTranscriber!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindOverlap-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        launcher = FakeRecorderLauncher()
        speech = FakeSpeechTranscriber()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func waitFor(_ what: String, _ cond: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 where !cond() { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(cond(), "Expected \(what) within five seconds")
    }

    func testQuittingFinalisesEveryUnfinishedRun() async throws {
        let r = MeetingRecorder(launcher: launcher, root: root, speech: speech)
        var finished: [MeetingRecord] = []
        r.onFinished = { finished.append($0) }

        r.start(event: .test("e1", startingIn: -60))
        await waitFor("first sessions") { self.speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let first = try XCTUnwrap(r.files)
        for url in [first.me, first.them] { try Data([1]).write(to: url) }
        speech.sessions.forEach { $0.holdsFinish = true }
        r.stop()
        launcher.exit(0)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(finished.isEmpty, "Expected the first run still waiting for its sessions")

        r.start(event: .test("e2", startingIn: -60))
        await waitFor("second sessions") { self.speech.sessions.count == 4 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let second = try XCTUnwrap(r.files)
        XCTAssertNotEqual(first.directory, second.directory)
        for url in [second.me, second.them] { try Data([1]).write(to: url) }
        speech.sessions[2...].forEach { $0.holdsFinish = true }

        r.shutdown()
        for (name, files) in [("first", first), ("second", second)] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: files.me.path), "Expected the \(name) run's microphone audio deleted when quitting")
            XCTAssertFalse(FileManager.default.fileExists(atPath: files.them.path), "Expected the \(name) run's other-side audio deleted when quitting")
        }
        XCTAssertEqual(finished.count, 2, "Expected both runs delivered through onFinished before shutdown returned")
        XCTAssertTrue(finished.allSatisfy(\.isFinal), "Expected both records final")

        speech.sessions.forEach { $0.releaseFinish() }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(finished.count, 2, "Expected each run delivered only once")
    }
}

