import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindMeetingRecorderTranscriptTests: XCTestCase {
    private var root: URL!
    private var launcher: FakeRecorderLauncher!
    private var speech: FakeSpeechTranscriber!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindTr-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        launcher = FakeRecorderLauncher()
        speech = FakeSpeechTranscriber()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func make() -> MeetingRecorder {
        MeetingRecorder(launcher: launcher, root: root, speech: speech)
    }

    private func ev() -> DingEvent { .test("e1", startingIn: -60) }

    private func line(_ ms: Int, _ track: RecorderTrack, _ text: String) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: ms + 400, track: track, text: text)
    }

    private func waitFor(_ what: String, _ cond: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 where !cond() { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(cond(), "Expected \(what) within five seconds")
    }

    private func touchAudio(_ r: MeetingRecorder) throws {
        let files = try XCTUnwrap(r.files, "Expected a run folder")
        try Data([1]).write(to: files.me)
        try Data([1]).write(to: files.them)
    }

    private func audioExists(_ r: MeetingRecorder) -> Bool {
        guard let f = r.files else { return false }
        return FileManager.default.fileExists(atPath: f.me.path) || FileManager.default.fileExists(atPath: f.them.path)
    }

    func testSessionsPerTrackLinesAndFinish() async throws {
        let r = make()
        var finished: [MeetingRecord] = []
        r.onFinished = { finished.append($0) }
        r.start(event: ev())
        await waitFor("two speech sessions") { self.speech.sessions.count == 2 }
        XCTAssertEqual(speech.prepared, 1, "Expected the engine to be prepared once")
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)

        var pcm = Data("{\"t\":\"pcm\",\"track\":\"them\",\"ms\":40,\"n\":1}\n".utf8)
        var bits = Float(0.5).bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { pcm.append(contentsOf: $0) }
        launcher.emit(pcm)
        let them = try XCTUnwrap(speech.sessions.first { $0.track == .them })
        let me = try XCTUnwrap(speech.sessions.first { $0.track == .me })
        XCTAssertEqual(them.chunks.map(\.samples), [[0.5]], "Expected the chunk to reach the others session")
        XCTAssertTrue(me.chunks.isEmpty, "Expected the microphone session to get nothing")

        them.say([line(5000, .them, "second")])
        me.say([line(1000, .me, "first")])
        XCTAssertEqual(r.current?.lines.map(\.text), ["first", "second"], "Expected lines merged in time order")

        me.holdsFinish = true
        r.stop()
        launcher.exit(0)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(audioExists(r), "Expected the audio to stay while recognition is still finishing")
        XCTAssertTrue(finished.isEmpty, "Expected no result before the sessions finished")
        me.releaseFinish()
        await waitFor("onFinished") { finished.count == 1 }
        XCTAssertEqual(finished.first?.lines.map(\.text), ["first", "second"])
        XCTAssertEqual(r.current?.isFinal, true)
        XCTAssertFalse(audioExists(r), "Expected the audio deleted after the sessions finished")
        XCTAssertTrue(speech.sessions.allSatisfy(\.finished))
    }

    func testUnexpectedExitStillFinishesOnce() async throws {
        let r = make()
        var finished: [MeetingRecord] = []
        r.onFinished = { finished.append($0) }
        r.start(event: ev())
        await waitFor("sessions") { self.speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try touchAudio(r)
        launcher.exit(1)
        await waitFor("onFinished") { finished.count == 1 }
        XCTAssertEqual(r.phase, .failed(.endedUnexpectedly))
        XCTAssertFalse(audioExists(r), "Expected the audio deleted after an unexpected exit")
    }

    func testSpeechProblemsKeepRecordingWithANote() async throws {
        for problem in [SpeechProblem.unavailable, .notAuthorized] {
            speech = FakeSpeechTranscriber()
            speech.problem = problem
            let r = make()
            r.start(event: .test("p-\(problem.rawValue)", startingIn: -60))
            await waitFor("the speech note") { r.current?.speechNote == problem }
            XCTAssertTrue(speech.sessions.isEmpty, "Expected no session with \(problem)")
            launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
            if case .recording = r.phase {} else { XCTFail("Expected recording to go on with \(problem), got \(r.phase)") }
            try touchAudio(r)
            launcher.exit(1)
            await waitFor("audio gone") { !self.audioExists(r) }
            XCTAssertFalse(audioExists(r), "Expected the audio deleted with \(problem)")
            launcher = FakeRecorderLauncher()
        }
    }

    func testSecondRecordingIsANewEntry() async throws {
        let r = make()
        var finished: [MeetingRecord] = []
        r.onFinished = { finished.append($0) }
        r.start(event: ev())
        await waitFor("sessions") { self.speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        speech.sessions[0].say([line(0, speech.sessions[0].track, "one")])
        r.stop()
        launcher.exit(0)
        await waitFor("first finished") { finished.count == 1 }
        let first = try XCTUnwrap(r.current)
        r.start(event: ev())
        let second = try XCTUnwrap(r.current)
        XCTAssertNotEqual(second.id, first.id, "Expected a new id for the second recording")
        XCTAssertTrue(second.lines.isEmpty, "Expected no lines in the new recording")
        XCTAssertEqual(finished.first?.lines.map(\.text), ["one"], "Expected the first record unchanged")
    }

    func testFailedLaunchLeavesNoCurrent() {
        struct Boom: Error {}
        launcher.launchError = Boom()
        let r = make()
        r.start(event: ev())
        XCTAssertNil(r.current, "Expected no current meeting after a failed launch")
    }
}
