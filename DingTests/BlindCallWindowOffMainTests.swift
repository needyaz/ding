import XCTest
import DingCore
@testable import Ding

private final class ScanLog: @unchecked Sendable {
    private let lock = NSLock()
    private var mainFlags: [Bool] = []
    func add(_ onMain: Bool) { lock.lock(); mainFlags.append(onMain); lock.unlock() }
    var all: [Bool] { lock.lock(); defer { lock.unlock() }; return mainFlags }
}

@MainActor
private final class SlowScanReader: CallWindowReading {
    var isTrusted = true
    let log = ScanLog()
    func requestAccess() {}
    func read(service: MeetingService) -> CallWindowSnapshot? {
        CallWindowSnapshot(participants: ["Ana"], speaking: "Ana", ownName: nil)
    }
    func scan(service: MeetingService) -> @Sendable () -> CallWindowSnapshot? {
        let log = log
        return {
            log.add(Thread.isMainThread)
            Thread.sleep(forTimeInterval: 1.5)
            return CallWindowSnapshot(participants: ["Ana"], speaking: "Ana", ownName: nil)
        }
    }
}

@MainActor
final class BlindCallWindowOffMainTests: IsolatedDefaultsTestCase {
    func testTheTimedReadingRunsOffTheMainThreadAndLeavesItFree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindOffMain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = SlowScanReader()
        let speech = FakeSpeechTranscriber()
        let launcher = FakeRecorderLauncher()
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let model = AppModel.test(calendar: calendar,
                                  recorder: MeetingRecorder(launcher: launcher, root: root, speech: speech),
                                  speech: speech, callWindow: reader)
        model.reload()
        model.startRecording()
        for _ in 0..<300 where speech.sessions.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")

        // Wait for the timed loop to start its first reading.
        let deadline = Date().addingTimeInterval(AppModel.callReadInterval + 3)
        while reader.log.all.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(reader.log.all.first, false,
                       "Expected the timed loop to take its reading through scan, off the main thread; got \(reader.log.all)")

        // While the slow reading runs, the main actor must keep answering.
        var ticks = 0
        let until = Date().addingTimeInterval(1.0)
        while Date() < until { try await Task.sleep(for: .milliseconds(50)); ticks += 1 }
        XCTAssertGreaterThan(ticks, 5, "Expected the main actor to stay responsive during a slow reading, got \(ticks) ticks")

        model.stopRecording()
        launcher.exit(0)
    }
}
