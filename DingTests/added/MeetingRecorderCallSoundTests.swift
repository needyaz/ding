import XCTest
import DingCore
@testable import Ding

@MainActor
final class MeetingRecorderCallSoundTests: XCTestCase {
    private var root: URL!
    private var fake: FakeRecorderLauncher!
    private let event = DingEvent.test("e1", startingIn: -60)
    private let notice = "No sound from the call yet. If others are talking, allow Ding in System Settings, Privacy & Security, Screen & System Audio Recording"
    private let noSound = "The call's sound is not being captured"

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingRecorderCallSoundTests-\(UUID().uuidString)")
        fake = FakeRecorderLauncher()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func startRecording() -> MeetingRecorder {
        let recorder = MeetingRecorder(launcher: fake, root: root, stopGrace: 10)
        recorder.start(event: event)
        return recorder
    }

    /// A sound chunk as the helper sends it: the pcm line, then the Float32 samples.
    private func emitChunk(_ track: String, ms: Int, samples: [Float]) {
        var data = Data("{\"t\":\"pcm\",\"track\":\"\(track)\",\"ms\":\(ms),\"n\":\(samples.count)}\n".utf8)
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            data.append(Data(bytes: &bits, count: 4))
        }
        fake.emit(data)
    }

    /// The same chunk as the helper may write it: the pcm line first, its samples in a write of their own.
    private func emitChunkInPieces(_ track: String, ms: Int, samples: [Float]) {
        fake.emitLine("{\"t\":\"pcm\",\"track\":\"\(track)\",\"ms\":\(ms),\"n\":\(samples.count)}")
        var data = Data()
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            data.append(Data(bytes: &bits, count: 4))
        }
        fake.emit(data)
    }

    /// One second of silence on the track for each second in the range.
    private func silence(_ track: String, seconds: Range<Int>) {
        for second in seconds { emitChunk(track, ms: second * 1000, samples: Array(repeating: 0, count: 16000)) }
    }

    private func caption(_ recorder: MeetingRecorder) -> String? {
        RecordingControlContent.make(availability: .available, target: event, phase: recorder.phase,
                                     warnings: recorder.warnings, now: Date()).caption
    }

    func testNoticeAfterThirtySecondsOfSilenceFromTheCall() {
        let recorder = startRecording()
        silence("them", seconds: 0..<30)
        XCTAssertTrue(recorder.warnings.contains(.noCallSound))
        XCTAssertEqual(caption(recorder)?.hasPrefix("Transcribing 0:"), true)
        XCTAssertTrue(caption(recorder)?.contains(" · " + notice) == true, caption(recorder) ?? "no caption")
    }

    func testNoNoticeBeforeThirtySeconds() {
        let recorder = startRecording()
        silence("them", seconds: 0..<29)
        XCTAssertFalse(recorder.warnings.contains(.noCallSound))
        XCTAssertEqual(caption(recorder)?.contains("No sound from the call yet"), false)
    }

    func testSoundFromTheCallBeforeThirtySecondsKeepsNoticeAway() {
        let recorder = startRecording()
        silence("them", seconds: 0..<10)
        emitChunk("them", ms: 10_000, samples: [0, 0, 0.25, 0])
        silence("them", seconds: 11..<40)
        XCTAssertFalse(recorder.warnings.contains(.noCallSound))
        XCTAssertEqual(caption(recorder)?.contains("No sound from the call yet"), false)
    }

    func testSoundFromTheCallAfterThirtySecondsRemovesNoticeForGood() {
        let recorder = startRecording()
        silence("them", seconds: 0..<30)
        XCTAssertTrue(recorder.warnings.contains(.noCallSound))
        emitChunk("them", ms: 30_000, samples: [0, -0.5, 0])
        XCTAssertFalse(recorder.warnings.contains(.noCallSound))
        XCTAssertEqual(caption(recorder)?.contains("No sound from the call yet"), false)
        silence("them", seconds: 31..<60)
        XCTAssertFalse(recorder.warnings.contains(.noCallSound))
        XCTAssertEqual(caption(recorder)?.contains("No sound from the call yet"), false)
    }

    func testMicrophoneSoundAloneReachingThirtySecondsBringsNotice() {
        let recorder = startRecording()
        silence("me", seconds: 0..<30)
        XCTAssertTrue(recorder.warnings.contains(.noCallSound))
        XCTAssertTrue(caption(recorder)?.contains(" · " + notice) == true)
    }

    func testNoticeComesWhenTheChunkCompletingThirtySecondsArrivesInItsOwnWrite() {
        let recorder = startRecording()
        silence("them", seconds: 0..<29)
        emitChunkInPieces("them", ms: 29_000, samples: Array(repeating: 0, count: 16000))
        XCTAssertTrue(recorder.warnings.contains(.noCallSound))
        XCTAssertTrue(caption(recorder)?.contains(" · " + notice) == true)
    }

    func testNoSystemAudioWarningShowsItsOwnCaptionWithoutTheNotice() {
        let recorder = startRecording()
        emitChunk("me", ms: 0, samples: [0])
        fake.emitLine("{\"t\":\"warn\",\"code\":\"no-system-audio\"}")
        silence("them", seconds: 0..<30)
        XCTAssertTrue(recorder.warnings.contains(.noSystemAudio))
        XCTAssertEqual(caption(recorder)?.contains(" · " + noSound), true)
        XCTAssertEqual(caption(recorder)?.contains("No sound from the call yet"), false)
    }
}
