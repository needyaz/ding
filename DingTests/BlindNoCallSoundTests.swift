import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindNoCallSoundTests: XCTestCase {
    private var root: URL!
    private var fake: FakeRecorderLauncher!
    private let event = DingEvent.test("e1", startingIn: -60)
    private let hint = "No sound from the call yet. If others are talking, allow Ding in System Settings, Privacy & Security, Screen & System Audio Recording"

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindNoCallSound-\(UUID().uuidString)")
        fake = FakeRecorderLauncher()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func startRecording() -> MeetingRecorder {
        let recorder = MeetingRecorder(launcher: fake, root: root, stopGrace: 10)
        recorder.start(event: event)
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        return recorder
    }

    /// Plays one sound chunk of `ms` milliseconds starting at `startMs`; `loud` puts a non-zero sample at the end.
    private func chunk(_ track: String, startMs: Int, ms: Int, loud: Bool = false) {
        let n = ms * 16
        fake.emitLine("{\"t\":\"pcm\",\"track\":\"\(track)\",\"ms\":\(startMs),\"n\":\(n)}")
        var samples = [Float](repeating: 0, count: n)
        if loud { samples[n - 1] = 0.5 }
        var data = Data()
        for s in samples { var bits = s.bitPattern.littleEndian; withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) } }
        fake.emit(data)
    }

    private func caption(_ recorder: MeetingRecorder) -> String {
        let now = Date()
        return RecordingControlContent.make(availability: .available, target: event, phase: recorder.phase,
                                            warnings: recorder.warnings, now: now).caption ?? ""
    }

    private func assertShown(_ recorder: MeetingRecorder, _ why: String, line: UInt = #line) {
        let c = caption(recorder)
        XCTAssertTrue(c.contains(" · " + hint), "Expected the caption to show the no-call-sound text \(why), but it was: \(c)", line: line)
    }

    private func assertHidden(_ recorder: MeetingRecorder, _ why: String, line: UInt = #line) {
        let c = caption(recorder)
        XCTAssertFalse(c.contains("No sound from the call yet"), "Expected no no-call-sound text \(why), but the caption was: \(c)", line: line)
    }

    func testSilentCallShowsTextOnlyAtThirtySeconds() {
        let recorder = startRecording()
        chunk("them", startMs: 0, ms: 29_000)
        assertHidden(recorder, "before 30 seconds")
        chunk("them", startMs: 29_000, ms: 1_000)
        assertShown(recorder, "once 30 seconds of silence were received")
        XCTAssertTrue(caption(recorder).hasPrefix("Transcribing 0:0"), "Expected the clock first, got: \(caption(recorder))")
    }

    func testMicrophoneChunksAloneBringTheText() {
        let recorder = startRecording()
        chunk("me", startMs: 0, ms: 15_000)
        assertHidden(recorder, "at 15 seconds")
        chunk("me", startMs: 15_000, ms: 15_000)
        assertShown(recorder, "when only microphone sound reached 30 seconds")
    }

    func testCallSoundBeforeThirtySecondsKeepsTextAway() {
        let recorder = startRecording()
        chunk("them", startMs: 0, ms: 10_000, loud: true)
        chunk("me", startMs: 10_000, ms: 25_000)
        assertHidden(recorder, "because the call was heard before 30 seconds")
    }

    func testCallSoundAfterThirtySecondsRemovesTextForGood() {
        let recorder = startRecording()
        chunk("them", startMs: 0, ms: 31_000)
        assertShown(recorder, "after 31 silent seconds")
        chunk("them", startMs: 31_000, ms: 1_000, loud: true)
        assertHidden(recorder, "after the call was heard")
        chunk("them", startMs: 32_000, ms: 5_000)
        assertHidden(recorder, "because it must not come back in this recording")
    }

    func testNoSystemAudioWarningReplacesTheText() {
        let recorder = startRecording()
        chunk("me", startMs: 0, ms: 31_000)
        assertShown(recorder, "after 31 silent seconds")
        fake.emitLine("{\"t\":\"warn\",\"code\":\"no-system-audio\"}")
        let c = caption(recorder)
        XCTAssertTrue(c.contains("The call's sound is not being captured"), "Expected the not-captured warning, got: \(c)")
        assertHidden(recorder, "while the not-captured warning is shown")
    }
}
