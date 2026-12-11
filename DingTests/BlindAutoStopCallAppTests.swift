import XCTest
import AppKit
import DingCore
@testable import Ding

@MainActor
private final class FakeMicrophone: MicrophoneUseSource {
    var bundleIDsUsingMicrophone: [String] = []
    var onChange: (() -> Void)?
    func set(_ ids: [String]) {
        bundleIDsUsingMicrophone = ids
        onChange?()
    }
}

private final class ClockBox: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor
final class BlindAutoStopCallAppTests: IsolatedDefaultsTestCase {
    private let zoom = "us.zoom.xos"

    private struct Rig {
        let model: AppModel
        let fake: FakeRecorderLauncher
        let speech: FakeSpeechTranscriber
        let mic: FakeMicrophone
        let clock: ClockBox
        let start: Date
        let eventID: String
    }

    private func rig(micAtStart: [String] = [], sleep: NotificationCenter? = nil) throws -> Rig {
        Pref.autoTranscribeSetting = .always
        let calendar = FakeCalendar()
        let event = DingEvent.test("now", startingIn: -60, minutes: 60)
        calendar.stubEvents = [event]
        calendar.access = .granted
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DingTests-\(UUID().uuidString)", isDirectory: true)
        let speech = FakeSpeechTranscriber()
        let recorder = MeetingRecorder(launcher: FakeRecorderLauncher(), root: root, speech: speech)
        let mic = FakeMicrophone()
        mic.bundleIDsUsingMicrophone = micAtStart
        let start = Date()
        let clock = ClockBox(start)
        let model = AppModel(calendar: calendar, notifier: FakeNotifier(), recorder: recorder,
                             meetings: MeetingsModel(store: MeetingStore(root: root)), speech: speech,
                             voices: MeetingVoices(embedder: { FakeVoiceEmbedder() }, audio: FakeThemAudio(),
                                                   isEnabled: { false }, store: FakeVoiceStore()),
                             checkNotifier: CheckNotifier(notifier: FakeCheckNotifier(), setting: { Pref.checkWhoSpokeSetting }),
                             voiceMemory: VoiceMemoryService(store: InMemoryVoiceStore(), access: FakeMeetingVoiceAccess(),
                                                             preferences: Preferences()),
                             microphone: mic, clock: { clock.now }, sleepNotifications: sleep)
        model.presentMeetings = {}
        model.startsControlServer = false
        model.reload()
        let fake = try XCTUnwrap(recorder.launcher as? FakeRecorderLauncher)
        XCTAssertEqual(fake.launches.count, 1, "Expected transcribing to start by itself")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        return Rig(model: model, fake: fake, speech: speech, mic: mic, clock: clock, start: start, eventID: event.id)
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

    private func spin(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func speak(_ r: Rig, _ text: String) {
        spin { r.speech.sessions.count >= 2 }
        let session = r.speech.sessions.first { $0.track == .me } ?? r.speech.sessions[0]
        session.say([TranscriptLine(startMs: 0, endMs: 500, track: session.track, text: text)])
    }

    private func isStopping(_ r: Rig) -> Bool { r.model.recorder.phase == .stopping }

    private func finishedRecord(_ r: Rig) -> MeetingRecord? {
        r.fake.exit(0)
        spin { r.model.recorder.current?.isFinal == true }
        return r.model.meetings.records.first { $0.eventID == r.eventID }
    }

    func testStopsThirtySecondsAfterCallAppReleasesMic() throws {
        let r = try rig(micAtStart: [zoom])
        speak(r, "hello there")
        r.clock.now = r.start.addingTimeInterval(60)
        r.mic.set([])
        r.clock.now = r.start.addingTimeInterval(60 + 29)
        r.model.followMeetings(now: Date())
        XCTAssertFalse(isStopping(r), "Expected transcribing to go on 29 seconds after Zoom released the microphone")
        r.clock.now = r.start.addingTimeInterval(60 + 30)
        r.model.followMeetings(now: Date())
        XCTAssertTrue(isStopping(r), "Expected transcribing to stop 30 seconds after Zoom released the microphone")
        let record = finishedRecord(r)
        XCTAssertEqual(record?.stopReason, .callEnded, "Expected the meeting's record to say the call ended")
        XCTAssertTrue(record?.lines.contains { $0.text == "hello there" } == true, "Expected the transcript to be complete up to the stop")
    }

    func testCallAppSeenLaterWhileTranscribingAlsoCounts() throws {
        let r = try rig()
        r.mic.set([zoom])
        r.mic.set([])
        r.clock.now = r.start.addingTimeInterval(30)
        r.model.followMeetings(now: Date())
        XCTAssertTrue(isStopping(r), "Expected a stop 30 seconds after a call app that began during transcribing let go")
    }

    func testCallAppHoldingMicKeepsGoingPastCalendarEndAndSilenceThenStopsAfterRelease() throws {
        let r = try rig(micAtStart: [zoom])
        chunk(r.fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(r.fake, "them", startMs: 1_000, ms: 300_000)
        XCTAssertFalse(isStopping(r), "Expected no 3-minute silence stop while a call app was seen")
        let end = Date().addingTimeInterval(60 * 60 + 60)
        r.model.followMeetings(now: end)
        XCTAssertFalse(isStopping(r), "Expected transcribing to go on past the calendar end while Zoom holds the microphone")
        r.mic.set([])
        chunk(r.fake, "them", startMs: 301_000, ms: 20_000)
        XCTAssertFalse(isStopping(r), "Expected the 3-minute silence stop not to apply after a call app was seen")
        r.clock.now = r.start.addingTimeInterval(30)
        r.model.followMeetings(now: end)
        XCTAssertTrue(isStopping(r), "Expected a stop 30 seconds after Zoom released the microphone")
    }

    func testNoCallAppStopsAtCalendarEndAndRecordsWhy() throws {
        let r = try rig()
        speak(r, "before the end")
        let end = try XCTUnwrap(r.model.recorder.event?.end)
        r.model.followMeetings(now: end)
        XCTAssertTrue(isStopping(r), "Expected a stop at the calendar end when no call app was seen")
        XCTAssertEqual(finishedRecord(r)?.stopReason, .calendarEnd, "Expected the record to say the calendar end stopped it")
    }

    func testOwnProcessesAndDictationAppsDoNotCount() throws {
        let own = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let ids = [own, own + ".recorder", own + ".audio", "com.superduper.superwhisper", "com.electron.wispr-flow",
                   "com.goodsnooze.MacWhisper", "com.prakashjoshipax.VoiceInk"]
        let a = try rig(micAtStart: ids)
        a.mic.set(ids)
        let end = try XCTUnwrap(a.model.recorder.event?.end)
        a.model.followMeetings(now: end)
        XCTAssertTrue(isStopping(a), "Expected the calendar end to stop transcribing when only Ding and dictation apps hold the microphone")
        let b = try rig(micAtStart: ids)
        chunk(b.fake, "them", startMs: 0, ms: 1_000, loud: true)
        chunk(b.fake, "them", startMs: 1_000, ms: 190_000)
        XCTAssertTrue(isStopping(b), "Expected the 3-minute silence stop to apply when only Ding and dictation apps hold the microphone")
    }

    func testTenQuietMinutesStopEvenWithCallAppHoldingMic() throws {
        let r = try rig(micAtStart: [zoom])
        r.clock.now = r.start.addingTimeInterval(10 * 60)
        r.model.followMeetings(now: Date())
        XCTAssertTrue(isStopping(r), "Expected a stop after 10 minutes without speech even while Zoom holds the microphone")
        XCTAssertEqual(finishedRecord(r)?.stopReason, .quiet, "Expected the record to say it was quiet for 10 minutes")
    }

    func testQuietMinutesAreCountedFromTheLastSpeech() throws {
        let r = try rig(micAtStart: [zoom])
        r.clock.now = r.start.addingTimeInterval(9 * 60)
        speak(r, "still here")
        r.clock.now = r.start.addingTimeInterval(10 * 60)
        r.model.followMeetings(now: Date())
        XCTAssertFalse(isStopping(r), "Expected transcribing to go on one minute after the last speech")
        r.clock.now = r.start.addingTimeInterval(19 * 60)
        r.model.followMeetings(now: Date())
        XCTAssertTrue(isStopping(r), "Expected a stop 10 minutes after the last speech")
    }

    func testTimeHandedToFollowMeetingsIsNotQuietTime() throws {
        let r = try rig()
        r.model.followMeetings(now: Date().addingTimeInterval(11 * 60))
        XCTAssertFalse(isStopping(r), "Expected a time handed to followMeetings, with the clock not moved, not to count as quiet time")
    }

    func testSleepStopsTranscribing() throws {
        let center = NotificationCenter()
        let r = try rig(micAtStart: [zoom], sleep: center)
        speak(r, "before sleep")
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertTrue(isStopping(r), "Expected the Mac going to sleep to stop transcribing")
        let record = finishedRecord(r)
        XCTAssertEqual(record?.stopReason, .macAsleep, "Expected the record to say the Mac was asleep")
        XCTAssertTrue(record?.lines.contains { $0.text == "before sleep" } == true, "Expected the transcript to be complete up to the stop")
    }
}
