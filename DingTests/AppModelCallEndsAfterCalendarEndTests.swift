import XCTest
import DingCore
@testable import Ding

@MainActor
private final class StubMicrophone: MicrophoneUseSource {
    var bundleIDsUsingMicrophone: [String] = []
    var onChange: (() -> Void)?
    func set(_ ids: [String]) {
        bundleIDsUsingMicrophone = ids
        onChange?()
    }
}

private final class StubClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
final class AppModelCallEndsAfterCalendarEndTests: IsolatedDefaultsTestCase {
    func testReleaseAfterCalendarEndWaitsThirtySecondsAndRecordsCallEnded() throws {
        Pref.autoTranscribeSetting = .always
        let calendar = FakeCalendar()
        let event = DingEvent.test("now", startingIn: -60, minutes: 60)
        calendar.stubEvents = [event]
        calendar.access = .granted
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DingTests-\(UUID().uuidString)", isDirectory: true)
        let speech = FakeSpeechTranscriber()
        let recorder = MeetingRecorder(launcher: FakeRecorderLauncher(), root: root, speech: speech)
        let mic = StubMicrophone()
        mic.bundleIDsUsingMicrophone = ["us.zoom.xos"]
        let start = Date()
        let clock = StubClock(start)
        let model = AppModel(calendar: calendar, notifier: FakeNotifier(), recorder: recorder,
                             meetings: MeetingsModel(store: MeetingStore(root: root)), speech: speech,
                             voices: MeetingVoices(embedder: { FakeVoiceEmbedder() }, audio: FakeThemAudio(),
                                                   isEnabled: { false }, store: FakeVoiceStore()),
                             checkNotifier: CheckNotifier(notifier: FakeCheckNotifier(), setting: { Pref.checkWhoSpokeSetting }),
                             voiceMemory: VoiceMemoryService(store: InMemoryVoiceStore(), access: FakeMeetingVoiceAccess(),
                                                             preferences: Preferences()),
                             microphone: mic, clock: { clock.now })
        model.presentMeetings = {}
        model.startsControlServer = false
        model.reload()
        let fake = try XCTUnwrap(recorder.launcher as? FakeRecorderLauncher)
        XCTAssertEqual(fake.launches.count, 1)

        let afterEnd = event.end.addingTimeInterval(120)
        clock.now = start.addingTimeInterval(60)
        mic.set([])
        clock.now = start.addingTimeInterval(60 + 29)
        model.followMeetings(now: afterEnd)
        XCTAssertNotEqual(recorder.phase, .stopping, "Expected transcribing to go on 29 seconds after the release, past the calendar end")
        clock.now = start.addingTimeInterval(60 + 30)
        model.followMeetings(now: afterEnd)
        XCTAssertEqual(recorder.phase, .stopping)
        fake.exit(0)
        let deadline = Date().addingTimeInterval(5)
        while recorder.current?.isFinal != true && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(model.meetings.records.first { $0.eventID == event.id }?.stopReason, .callEnded)
    }
}
