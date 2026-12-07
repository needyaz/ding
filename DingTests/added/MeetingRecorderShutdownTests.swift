import XCTest
import DingCore
@testable import Ding

@MainActor
final class MeetingRecorderShutdownTests: XCTestCase {
    private var root: URL!
    private var fake: FakeRecorderLauncher!
    private var speech: FakeSpeechTranscriber!
    private var recorder: MeetingRecorder!
    private var finished: [MeetingRecord] = []

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ShutdownTests-\(UUID().uuidString)")
        fake = FakeRecorderLauncher()
        speech = FakeSpeechTranscriber()
        recorder = MeetingRecorder(launcher: fake, root: root, speech: speech)
        recorder.onFinished = { [unowned self] in finished.append($0) }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    private func event(_ id: String) -> DingEvent {
        DingEvent(id: id, title: id, start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 1800),
                  link: MeetingLink(service: .zoom, url: URL(string: "https://zoom.us/j/1")!))
    }

    private func writeAudio(_ files: MeetingFiles) throws {
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
    }

    private func audioExists(_ files: MeetingFiles) -> Bool {
        FileManager.default.fileExists(atPath: files.me.path) || FileManager.default.fileExists(atPath: files.them.path)
    }

    func testShutdownFinishesAnEarlierRunStillFinishingItsSessions() async throws {
        recorder.start(event: event("first"))
        try await wait("first sessions") { speech.sessions.count == 2 }
        let first = try XCTUnwrap(recorder.files)
        speech.sessions.forEach { $0.holdsFinish = true }
        try writeAudio(first)
        recorder.stop()
        fake.exit(0)

        recorder.start(event: event("second"))
        try await wait("second sessions") { speech.sessions.count == 4 }
        let second = try XCTUnwrap(recorder.files)
        try writeAudio(second)

        recorder.shutdown()

        XCTAssertEqual(finished.filter { $0.eventID == "first" }.count, 1)
        XCTAssertEqual(finished.filter { $0.eventID == "second" }.count, 1)
        XCTAssertTrue(finished.allSatisfy(\.isFinal))
        XCTAssertFalse(audioExists(first))
        XCTAssertFalse(audioExists(second))

        // The earlier run's transcript work ends later, but its record is delivered only once.
        speech.sessions.forEach { $0.releaseFinish() }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(finished.filter { $0.eventID == "first" }.count, 1)
    }
}
