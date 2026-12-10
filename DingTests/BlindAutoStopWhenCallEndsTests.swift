import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindAutoStopWhenCallEndsTests: IsolatedDefaultsTestCase {
    private let limitMs = 180_000

    private func model(minutes: Int = 60) -> AppModel {
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60, minutes: minutes)]
        calendar.access = .granted
        return AppModel.test(calendar: calendar)
    }

    private func launcher(_ m: AppModel) throws -> FakeRecorderLauncher {
        try XCTUnwrap(m.recorder.launcher as? FakeRecorderLauncher)
    }

    private func chunk(_ fake: FakeRecorderLauncher, _ track: String, startMs: Int, ms: Int, loud: Bool = false) {
        let n = ms * 16
        fake.emitLine("{\"t\":\"pcm\",\"track\":\"\(track)\",\"ms\":\(startMs),\"n\":\(n)}")
        var samples = [Float](repeating: 0, count: n)
        if loud { samples[0] = 0.5 }
        var data = Data()
        for s in samples { var bits = s.bitPattern.littleEndian; withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) } }
        fake.emit(data)
    }

    private func startAuto() throws -> (AppModel, FakeRecorderLauncher) {
        Pref.autoTranscribeSetting = .always
        let m = model()
        m.reload()
        let fake = try launcher(m)
        XCTAssertEqual(fake.launches.count, 1, "Expected transcribing to start by itself")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        return (m, fake)
    }

    func testAlwaysStopsAfterThreeSilentMinutesFollowingTheOtherSide() throws {
        let (m, fake) = try startAuto()
        chunk(fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(fake, "them", startMs: 1_000, ms: 170_000)
        XCTAssertNotEqual(m.recorder.phase, .stopping, "Expected transcribing to go on before 3 minutes of silence")
        chunk(fake, "them", startMs: 171_000, ms: 10_000)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected transcribing to stop after 3 minutes of silence from the other side")
        XCTAssertEqual(fake.sent, ["stop"], "Expected the helper to be told to stop")
        let content = RecordingControlContent.make(availability: .available, target: m.recordingTarget, phase: m.recorder.phase,
                                                   warnings: m.recorder.warnings, now: Date())
        XCTAssertEqual(content.caption, "Finishing…", "Expected the menu to show Finishing…")
        fake.exit(0)
        XCTAssertEqual(m.recorder.phase, .idle, "Expected the run to complete after the helper exits")
    }

    func testOtherSideSpeakingAgainRestartsTheCount() throws {
        let (m, fake) = try startAuto()
        chunk(fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(fake, "them", startMs: 1_000, ms: 150_000)
        chunk(fake, "them", startMs: 151_000, ms: 1_000, loud: true)
        chunk(fake, "them", startMs: 152_000, ms: 150_000)
        XCTAssertNotEqual(m.recorder.phase, .stopping,
                          "Expected the silence count to start over when the other side spoke again")
        chunk(fake, "them", startMs: 302_000, ms: 40_000)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected a stop 3 minutes after the last time the other side was heard")
    }

    func testAskEachTimeYesStopsAfterSilence() throws {
        Pref.autoTranscribeSetting = .askEachTime
        let m = model()
        var answer: (@MainActor (Bool) -> Void)?
        m.askToTranscribe = { _, reply in answer = reply }
        m.reload()
        m.followMeetings(now: Date())
        answer?(true)
        let fake = try launcher(m)
        XCTAssertEqual(fake.launches.count, 1, "Expected yes to start transcribing")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        chunk(fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(fake, "them", startMs: 1_000, ms: limitMs + 1_000)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected a stop after 3 silent minutes following yes")
    }

    func testManualTranscribingIsNotStoppedBySilence() throws {
        Pref.autoTranscribeSetting = .never
        let m = model()
        m.reload()
        m.startRecording()
        let fake = try launcher(m)
        XCTAssertEqual(fake.launches.count, 1, "Expected the manual start to launch")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        chunk(fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(fake, "them", startMs: 1_000, ms: limitMs + 60_000)
        if case .recording = m.recorder.phase {} else {
            XCTFail("Expected manual transcribing to go on after 3 minutes of silence, got \(m.recorder.phase)")
        }
    }

    func testNeverHeardIsNotStoppedBySilenceButStopsAtEnd() throws {
        let (m, fake) = try startAuto()
        chunk(fake, "them", startMs: 0, ms: limitMs + 120_000)
        chunk(fake, "me", startMs: 0, ms: limitMs + 120_000, loud: true)
        if case .recording = m.recorder.phase {} else {
            XCTFail("Expected no silence stop when the other side was never heard, got \(m.recorder.phase)")
        }
        let end = try XCTUnwrap(m.recorder.event?.end)
        m.followMeetings(now: end)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected a stop at the meeting's end time")
    }

    func testStoppedTranscriptCanBeOpenedAndCopied() throws {
        let (m, fake) = try startAuto()
        let id = try XCTUnwrap(m.recorder.event?.id)
        chunk(fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(fake, "them", startMs: 1_000, ms: limitMs + 1_000)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected a stop after 3 silent minutes")
        fake.exit(0)
        let deadline = Date().addingTimeInterval(5)
        while m.recorder.current?.isFinal != true && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(m.recorder.current?.isFinal, true, "Expected the transcript to be finished and kept")
        let record = m.meetings.records.first { $0.eventID == id }
        XCTAssertNotNil(record, "Expected the finished record among the meetings")
        m.meetings.selectedID = record?.id
        var copied: [String] = []
        m.copyTranscript(copy: { copied.append($0) })
        XCTAssertEqual(copied.count, m.selectedTranscriptText == nil ? 0 : 1,
                       "Expected the transcript to be copyable like any other")
    }
}
