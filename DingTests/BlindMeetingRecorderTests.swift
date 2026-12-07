import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindMeetingRecorderTests: XCTestCase {
    private var root: URL!
    private var launcher: FakeRecorderLauncher!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindRec-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        launcher = FakeRecorderLauncher()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func ev(_ id: String = "e1") -> DingEvent { .test(id, startingIn: -60) }

    private func recorder(grace: TimeInterval = 10, availability: RecorderAvailability = .available) -> MeetingRecorder {
        MeetingRecorder(launcher: launcher, root: root, availability: availability, stopGrace: grace)
    }

    private func touchAudio(_ r: MeetingRecorder) throws {
        let files = try XCTUnwrap(r.files, "Expected the recorder to have a run folder")
        try Data([1]).write(to: files.me)
        try Data([1]).write(to: files.them)
    }

    private func assertAudioGone(_ r: MeetingRecorder, _ why: String) {
        guard let f = r.files else { return XCTFail("Expected a run folder") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.me.path), "Expected me.m4a deleted \(why), but it is still there")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.them.path), "Expected them.m4a deleted \(why), but it is still there")
    }

    func testStartLaunchesInOwnFolderAndRecordsOnFirstFrame() {
        let r = recorder()
        r.start(event: ev())
        let dir = root.appendingPathComponent("Meetings/e1").path
        XCTAssertEqual(launcher.launches, [["record", "--dir", dir]], "Expected one launch into the meeting folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir), "Expected the folder to exist")
        XCTAssertEqual(r.phase, .starting)
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        if case .recording = r.phase {} else { XCTFail("Expected .recording after the first frame, got \(r.phase)") }
        r.start(event: ev())
        XCTAssertEqual(launcher.launches.count, 1, "Expected no second launch while recording")
    }

    func testStopSendsStopAndDeletesAudio() throws {
        let r = recorder()
        r.start(event: ev())
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)
        r.stop()
        XCTAssertEqual(launcher.sent, ["stop"])
        XCTAssertEqual(r.phase, .stopping)
        launcher.exit(0)
        XCTAssertEqual(r.phase, .idle)
        assertAudioGone(r, "after stopping")
    }

    func testUnexpectedExitFailsAndDeletesAudio() throws {
        let r = recorder()
        r.start(event: ev())
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)
        launcher.exit(1)
        XCTAssertEqual(r.phase, .failed(.endedUnexpectedly))
        assertAudioGone(r, "after an unexpected exit")
    }

    func testMicrophoneRefusalGivesDeniedFailureAndWarning() {
        let r = recorder()
        r.start(event: ev())
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        launcher.emitError("no microphone access: allow Yogurt in System Settings, Privacy & Security, Microphone")
        XCTAssertTrue(r.warnings.contains(.micRefused), "Expected .micRefused in warnings")
        launcher.exit(1)
        XCTAssertEqual(r.phase, .failed(.microphoneDenied))
    }

    func testGraceTimeoutTerminatesAndDeletesAudio() throws {
        let r = recorder(grace: 0.1)
        r.start(event: ev())
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)
        r.stop()
        let done = expectation(description: "grace")
        Task { @MainActor in
            for _ in 0..<50 where r.phase != .idle { try? await Task.sleep(nanoseconds: 50_000_000) }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(r.phase, .idle)
        XCTAssertTrue(launcher.terminated, "Expected the helper to be terminated after the grace time")
        assertAudioGone(r, "after the grace time")
    }

    func testShutdownStopsAndDeletesAudio() throws {
        let r = recorder()
        r.start(event: ev())
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)
        r.shutdown()
        XCTAssertTrue(launcher.sent.contains("stop"), "Expected stop to be sent on shutdown")
        assertAudioGone(r, "on shutdown")
    }

    func testLeftoverAudioRemovedAtInit() throws {
        let dir = root.appendingPathComponent("Meetings/old")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("me.m4a"))
        try Data([1]).write(to: dir.appendingPathComponent("meeting.json"))
        _ = recorder()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("me.m4a").path), "Expected leftover audio removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("meeting.json").path), "Expected meeting.json kept")
    }

    func testSecondRunUsesNewFolderAndEarlierExitChangesNothing() throws {
        let r = recorder()
        r.start(event: ev())
        launcher.exit(1)
        r.start(event: ev())
        XCTAssertEqual(launcher.launches.last?.last, root.appendingPathComponent("Meetings/e1-2").path)
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)
        launcher.exit(1, launch: 0)
        if case .recording = r.phase {} else { XCTFail("Expected the second run still recording, got \(r.phase)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(r.files).me.path), "Expected the second run's audio untouched")
    }

    func testNoLaunchWhenUnavailableAndLaunchErrorFails() {
        let r = recorder(availability: .needsNewerMacOS)
        r.start(event: ev())
        XCTAssertTrue(launcher.launches.isEmpty, "Expected no launch on an old macOS")
        struct Boom: Error {}
        let l2 = FakeRecorderLauncher()
        l2.launchError = Boom()
        let r2 = MeetingRecorder(launcher: l2, root: root)
        r2.start(event: ev("e2"))
        XCTAssertEqual(r2.phase, .failed(.couldNotStart))
    }

    func testAppModelStartsRecordingForInProgressEvent() {
        let model = AppModel.test()
        XCTAssertTrue(model.recorder.launcher is FakeRecorderLauncher, "Expected tests to use the fake launcher")
        let now = Date()
        model.now = now
        model.events = [.test("x", startingIn: -60, from: now)]
        XCTAssertEqual(model.recordingTarget?.id, "x")
        model.startRecording()
        XCTAssertEqual((model.recorder.launcher as? FakeRecorderLauncher)?.launches.count, 1)
    }
}
