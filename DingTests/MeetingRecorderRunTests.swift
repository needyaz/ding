import XCTest
import DingCore
@testable import Ding

@MainActor
final class MeetingRecorderRunTests: XCTestCase {
    private var root: URL!
    private var fake: FakeRecorderLauncher!
    private let event = DingEvent.test("e1", startingIn: -60)

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingRecorderTests-\(UUID().uuidString)")
        fake = FakeRecorderLauncher()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func recorder(grace: TimeInterval = 10, availability: RecorderAvailability = .available) -> MeetingRecorder {
        MeetingRecorder(launcher: fake, root: root, availability: availability, stopGrace: grace)
    }

    private func writeAudio(_ recorder: MeetingRecorder) throws {
        let files = try XCTUnwrap(recorder.files)
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
    }

    private func audioExists(_ recorder: MeetingRecorder) -> Bool {
        guard let files = recorder.files else { return false }
        return FileManager.default.fileExists(atPath: files.me.path) || FileManager.default.fileExists(atPath: files.them.path)
    }

    private func recording() -> MeetingRecorder {
        let recorder = recorder()
        recorder.start(event: event)
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        return recorder
    }

    func testStartLaunchesIntoItsOwnFolderAndRecordsAfterTheFirstFrame() {
        let recorder = recorder()
        recorder.start(event: event)
        let folder = root.appendingPathComponent("Meetings/e1").path
        XCTAssertEqual(fake.launches, [["record", "--dir", folder]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder))
        XCTAssertEqual(recorder.phase, .starting)
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        guard case .recording = recorder.phase else { return XCTFail("not recording: \(recorder.phase)") }
        recorder.start(event: event)
        XCTAssertEqual(fake.launches.count, 1)
    }

    func testStopThenExit() {
        let recorder = recording()
        recorder.stop()
        XCTAssertEqual(fake.sent, ["stop"])
        XCTAssertEqual(recorder.phase, .stopping)
        fake.exit(0)
        XCTAssertEqual(recorder.phase, .idle)
    }

    func testGraceTimeTerminates() async throws {
        let recorder = recorder(grace: 0.1)
        recorder.start(event: event)
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        recorder.stop()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(fake.terminated)
        XCTAssertEqual(recorder.phase, .idle)
    }

    func testFailures() {
        let denied = recording()
        fake.emitError("no microphone access: allow Yogurt in System Settings, Privacy & Security, Microphone")
        XCTAssertTrue(denied.warnings.contains(.micRefused))
        fake.exit(1)
        XCTAssertEqual(denied.phase, .failed(.microphoneDenied))

        let plain = recording()
        fake.exit(1)
        XCTAssertEqual(plain.phase, .failed(.endedUnexpectedly))

        fake.launchError = NSError(domain: "test", code: 1)
        let broken = recorder()
        broken.start(event: event)
        XCTAssertEqual(broken.phase, .failed(.couldNotStart))
    }

    func testStartAfterFailureAndWarningsReset() {
        let recorder = recorder()
        recorder.start(event: event)
        fake.emitLine("{\"t\":\"warn\",\"code\":\"no-system-audio\"}")
        XCTAssertEqual(recorder.warnings, [.noSystemAudio])
        fake.exit(1)
        recorder.start(event: event)
        XCTAssertEqual(recorder.warnings, [])
        XCTAssertEqual(fake.launches.count, 2)
    }

    func testUnavailableNeverLaunches() {
        let recorder = recorder(availability: .needsNewerMacOS)
        recorder.start(event: event)
        XCTAssertTrue(fake.launches.isEmpty)
        XCTAssertEqual(recorder.phase, .idle)
    }

    func testShutdownStopsAndDeletesAudio() throws {
        let recorder = recording()
        try writeAudio(recorder)
        recorder.shutdown()
        XCTAssertEqual(fake.sent, ["stop"])
        XCTAssertTrue(fake.terminated)
        XCTAssertFalse(audioExists(recorder))
    }

    func testAudioIsDeletedOnEveryPath() throws {
        let stopped = recording()
        try writeAudio(stopped)
        stopped.stop()
        fake.exit(0)
        XCTAssertFalse(audioExists(stopped))

        let crashed = recording()
        try writeAudio(crashed)
        fake.exit(1)
        XCTAssertFalse(audioExists(crashed))
    }

    func testLeftoverAudioIsDeletedAtLaunchAndOtherFilesStay() throws {
        let folder = root.appendingPathComponent("Meetings/old")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["me.m4a", "them.m4a", "meeting.json"] { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        _ = recorder()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["meeting.json"])
    }

    func testAnEarlierRunNeverTouchesALaterOne() throws {
        let recorder = recorder()
        recorder.start(event: event)
        fake.exit(1)
        recorder.start(event: event)
        XCTAssertEqual(fake.launches.last?.last, root.appendingPathComponent("Meetings/e1-2").path)
        try writeAudio(recorder)
        fake.exit(1, launch: 0)
        XCTAssertEqual(recorder.phase, .starting)
        XCTAssertTrue(audioExists(recorder))
    }
}
