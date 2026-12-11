import XCTest
import DingCore
@testable import Ding

@MainActor
private final class ManualFakeMicrophone: MicrophoneUseSource {
    var bundleIDsUsingMicrophone: [String] = []
    var onChange: (() -> Void)?
    func set(_ ids: [String]) {
        bundleIDsUsingMicrophone = ids
        onChange?()
    }
}

private final class ManualClockBox: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
final class BlindManualStartNoAutoStopTests: IsolatedDefaultsTestCase {
    private struct Rig {
        let model: AppModel
        let fake: FakeRecorderLauncher
        let mic: ManualFakeMicrophone
        let clock: ManualClockBox
        let start: Date
    }

    private func manualRig(micAtStart: [String]) throws -> Rig {
        Pref.autoTranscribeSetting = .never
        let calendar = FakeCalendar()
        calendar.stubEvents = [DingEvent.test("now", startingIn: -60, minutes: 600)]
        calendar.access = .granted
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DingTests-\(UUID().uuidString)", isDirectory: true)
        let speech = FakeSpeechTranscriber()
        let recorder = MeetingRecorder(launcher: FakeRecorderLauncher(), root: root, speech: speech)
        let mic = ManualFakeMicrophone()
        mic.bundleIDsUsingMicrophone = micAtStart
        let start = Date()
        let clock = ManualClockBox(start)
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
        XCTAssertEqual(fake.launches.count, 0, "Expected nothing to start by itself with the automatic setting off")
        model.startRecording()
        XCTAssertEqual(fake.launches.count, 1, "Expected the start by hand to launch transcribing")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        return Rig(model: model, fake: fake, mic: mic, clock: clock, start: start)
    }

    func testHandStartedTranscribingIsNotStoppedByTenQuietMinutes() throws {
        let r = try manualRig(micAtStart: [])
        r.clock.now = r.start.addingTimeInterval(11 * 60)
        r.model.followMeetings(now: Date())
        XCTAssertNotEqual(r.model.recorder.phase, .stopping,
                          "Expected transcribing started by hand to go on after 11 minutes without speech, but it was stopped")
    }

    func testHandStartedTranscribingIsNotStoppedAfterCallAppReleasesMic() throws {
        let r = try manualRig(micAtStart: ["us.zoom.xos"])
        r.clock.now = r.start.addingTimeInterval(60)
        r.mic.set([])
        r.clock.now = r.start.addingTimeInterval(60 + 45)
        r.model.followMeetings(now: Date())
        XCTAssertNotEqual(r.model.recorder.phase, .stopping,
                          "Expected transcribing started by hand to go on 45 seconds after a call app released the microphone, but it was stopped")
    }
}
