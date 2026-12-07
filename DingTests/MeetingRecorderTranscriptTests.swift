import XCTest
import DingCore
@testable import Ding

@MainActor
final class MeetingRecorderTranscriptTests: XCTestCase {
    private var root: URL!
    private var fake: FakeRecorderLauncher!
    private var speech: FakeSpeechTranscriber!
    private var recorder: MeetingRecorder!
    private var finished: [MeetingRecord] = []
    private let event = DingEvent(id: "e1", title: "Standup", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 1800),
                                  link: MeetingLink(service: .zoom, url: URL(string: "https://zoom.us/j/1")!))

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("TranscriptTests-\(UUID().uuidString)")
        fake = FakeRecorderLauncher()
        speech = FakeSpeechTranscriber()
        recorder = MeetingRecorder(launcher: fake, root: root, speech: speech)
        recorder.onFinished = { [unowned self] in finished.append($0) }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func wait(_ what: String = "condition", _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    private func session(_ track: RecorderTrack) throws -> FakeSpeechSession {
        try XCTUnwrap(speech.sessions.first { $0.track == track })
    }

    private func writeAudio() throws {
        let files = try XCTUnwrap(recorder.files)
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
    }

    private var audioExists: Bool {
        guard let files = recorder.files else { return false }
        return FileManager.default.fileExists(atPath: files.me.path) || FileManager.default.fileExists(atPath: files.them.path)
    }

    private func line(_ ms: Int, _ track: RecorderTrack, _ text: String) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: ms + 500, track: track, text: text)
    }

    private func startRecording() async throws {
        recorder.start(event: event)
        try await wait("sessions") { speech.sessions.count == 2 }
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
    }

    func testStoppingWhileTheSpeechQuestionIsOpenSaysSoAndDeletesAudio() async throws {
        speech.holdsPrepare = true
        recorder.start(event: event)
        try await wait("prepare") { speech.prepared == 1 }
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try writeAudio()
        recorder.stop()
        fake.exit(0)
        try await wait("finished") { finished.count == 1 }
        XCTAssertEqual(finished.first?.speechNote, .notAuthorized)
        XCTAssertTrue(finished.first?.lines.isEmpty ?? false)
        XCTAssertFalse(audioExists)
        speech.holdsPrepare = false
    }

    func testStartPreparesAndOpensOneSessionPerTrack() async throws {
        try await startRecording()
        XCTAssertEqual(speech.prepared, 1)
        XCTAssertEqual(Set(speech.sessions.map(\.track)), [.me, .them])
        XCTAssertEqual(recorder.current?.id, "e1")
        XCTAssertEqual(recorder.current?.title, "Standup")
        XCTAssertEqual(recorder.current?.service, "Zoom")
        XCTAssertEqual(recorder.current?.isFinal, false)
    }

    func testSoundReachesOnlyItsTracksSession() async throws {
        try await startRecording()
        var data = Data("{\"t\":\"pcm\",\"track\":\"them\",\"ms\":40,\"n\":1}\n".utf8)
        var bits = Float(0.25).bitPattern.littleEndian
        data.append(Data(bytes: &bits, count: 4))
        fake.emit(data)
        XCTAssertEqual(try session(.them).chunks, [PcmChunk(track: .them, startMs: 40, samples: [0.25])])
        XCTAssertTrue(try session(.me).chunks.isEmpty)
    }

    func testLinesGrowTheRecordAndStopFinishesIt() async throws {
        try await startRecording()
        try session(.them).say([line(2000, .them, "b")])
        try session(.me).say([line(2000, .me, "a"), line(500, .me, "first")])
        XCTAssertEqual(recorder.current?.lines.map(\.text), ["first", "a", "b"])
        try writeAudio()
        recorder.stop()
        fake.exit(0)
        try await wait("finished") { finished.count == 1 }
        XCTAssertTrue(speech.sessions.allSatisfy(\.finished))
        XCTAssertEqual(finished[0].isFinal, true)
        XCTAssertEqual(finished[0].lines.count, 3)
        XCTAssertEqual(recorder.current, finished[0])
        XCTAssertFalse(audioExists)
    }

    func testAudioStaysUntilTheSessionsHaveFinished() async throws {
        try await startRecording()
        speech.sessions.forEach { $0.holdsFinish = true }
        try writeAudio()
        recorder.stop()
        fake.exit(0)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(audioExists)
        XCTAssertTrue(finished.isEmpty)
        speech.sessions.forEach { $0.releaseFinish() }
        try await wait("finished") { finished.count == 1 }
        XCTAssertFalse(audioExists)
    }

    func testAnUnexpectedEndStillFinishes() async throws {
        try await startRecording()
        try writeAudio()
        fake.exit(1)
        try await wait("finished") { finished.count == 1 }
        XCTAssertEqual(recorder.phase, .failed(.endedUnexpectedly))
        XCTAssertFalse(audioExists)
    }

    func testASpeechProblemMakesNoSessionsAndNoTranscript() async throws {
        for problem in [SpeechProblem.unavailable, .notAuthorized] {
            speech.problem = problem
            recorder.start(event: event)
            try await wait("note") { recorder.current?.speechNote == problem }
            XCTAssertTrue(speech.sessions.isEmpty)
            fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
            XCTAssertEqual(recorder.phase.isRecording, true)
            try writeAudio()
            fake.exit(1)
            XCTAssertFalse(audioExists, "Expected nothing to wait for, so the audio is gone at once")
            XCTAssertEqual(finished.count, 1)
            finished = []
        }
    }

    func testASecondRecordingIsItsOwnRecord() async throws {
        try await startRecording()
        try session(.me).say([line(0, .me, "one")])
        recorder.stop()
        fake.exit(0)
        try await wait("finished") { finished.count == 1 }
        let first = try XCTUnwrap(finished.first)
        recorder.start(event: event)
        XCTAssertNotEqual(recorder.current?.id, first.id)
        XCTAssertEqual(recorder.current?.lines, [])
        XCTAssertEqual(finished.first, first)
    }

    func testAFailedLaunchMakesNoRecord() {
        fake.launchError = NSError(domain: "test", code: 1)
        recorder.start(event: event)
        XCTAssertNil(recorder.current)
    }

    func testShutdownReportsTheLinesSoFarAndDeletesTheAudio() async throws {
        try await startRecording()
        try session(.me).say([line(0, .me, "one")])
        try writeAudio()
        recorder.shutdown()
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(finished[0].lines.count, 1)
        XCTAssertFalse(audioExists)
    }

    func testShutdownWhileSessionsAreFinishingDeletesTheAudio() async throws {
        try await startRecording()
        try session(.me).holdsFinish = true
        try writeAudio()
        recorder.stop()
        fake.exit(0)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(audioExists)
        recorder.shutdown()
        XCTAssertEqual(finished.count, 1)
        XCTAssertFalse(audioExists)
        try session(.me).releaseFinish()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(finished.count, 1)
    }
}

private extension RecorderPhase {
    var isRecording: Bool { if case .recording = self { true } else { false } }
}
