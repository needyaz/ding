import XCTest
import DingCore
@testable import Ding

@MainActor
private final class ManualStubMicrophone: MicrophoneUseSource {
    var bundleIDsUsingMicrophone: [String] = []
    var onChange: (() -> Void)?
    func set(_ ids: [String]) {
        bundleIDsUsingMicrophone = ids
        onChange?()
    }
}

private final class ManualStubClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

/// Transcribing started by hand runs until stopped; transcribing that started by itself still ends on quiet and call release.
@MainActor
final class AppModelManualTranscribeTests: IsolatedDefaultsTestCase {
    private func model(setting: AutoTranscribe, mic: ManualStubMicrophone, clock: ManualStubClock,
                       event: DingEvent) -> (AppModel, MeetingRecorder) {
        Pref.autoTranscribeSetting = setting
        let calendar = FakeCalendar()
        calendar.stubEvents = [event]
        calendar.access = .granted
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DingTests-\(UUID().uuidString)", isDirectory: true)
        let speech = FakeSpeechTranscriber()
        let recorder = MeetingRecorder(launcher: FakeRecorderLauncher(), root: root, speech: speech)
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
        return (model, recorder)
    }

    func testManualTranscribingIsNotStoppedAfterTenQuietMinutes() throws {
        let start = Date()
        let clock = ManualStubClock(start)
        let event = DingEvent.test("now", startingIn: -60, minutes: 60)
        let (model, recorder) = model(setting: .never, mic: ManualStubMicrophone(), clock: clock, event: event)
        model.reload()
        model.startRecording()
        let fake = try XCTUnwrap(recorder.launcher as? FakeRecorderLauncher)
        XCTAssertEqual(fake.launches.count, 1, "Expected the manual start to launch")
        clock.now = start.addingTimeInterval(10 * 60 + 1)
        model.followMeetings(now: start)
        XCTAssertNotEqual(recorder.phase, .stopping, "Expected manual transcribing to go on after 10 minutes with no speech")
    }

    func testManualTranscribingIsNotStoppedThirtySecondsAfterCallRelease() throws {
        let start = Date()
        let clock = ManualStubClock(start)
        let mic = ManualStubMicrophone()
        mic.bundleIDsUsingMicrophone = ["us.zoom.xos"]
        let event = DingEvent.test("now", startingIn: -60, minutes: 60)
        let (model, recorder) = model(setting: .never, mic: mic, clock: clock, event: event)
        model.reload()
        model.startRecording()
        let fake = try XCTUnwrap(recorder.launcher as? FakeRecorderLauncher)
        XCTAssertEqual(fake.launches.count, 1, "Expected the manual start to launch")
        clock.now = start.addingTimeInterval(60)
        mic.set([])
        clock.now = start.addingTimeInterval(60 + 30)
        model.followMeetings(now: start)
        XCTAssertNotEqual(recorder.phase, .stopping, "Expected manual transcribing to go on 30 seconds after a call app let go")
    }

    func testAutomaticTranscribingStillStopsAfterTenQuietMinutes() throws {
        let start = Date()
        let clock = ManualStubClock(start)
        let event = DingEvent.test("now", startingIn: -60, minutes: 60)
        let (model, recorder) = model(setting: .always, mic: ManualStubMicrophone(), clock: clock, event: event)
        model.reload()
        let fake = try XCTUnwrap(recorder.launcher as? FakeRecorderLauncher)
        XCTAssertEqual(fake.launches.count, 1, "Expected transcribing to start by itself")
        clock.now = start.addingTimeInterval(10 * 60)
        model.followMeetings(now: start)
        XCTAssertEqual(recorder.phase, .stopping, "Expected automatic transcribing to stop after 10 minutes with no speech")
    }
}
