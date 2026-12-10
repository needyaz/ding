import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// Automatic transcribing, reached through the model's reload and the menu a user sees.
@MainActor
final class AppModelAutoTranscribeTests: IsolatedDefaultsTestCase {
    private func model(events: [DingEvent], setting: AutoTranscribe) -> AppModel {
        Pref.autoTranscribeSetting = setting
        let calendar = FakeCalendar()
        calendar.stubEvents = events
        calendar.access = .granted
        return AppModel.test(calendar: calendar)
    }

    func testSettingDefaultsToNeverAndReadsUnknownAsNever() {
        Pref.registerDefaults()
        XCTAssertEqual(Pref.autoTranscribeSetting, .never)
        Pref.defaults.set("sometimes", forKey: Pref.autoTranscribe)
        XCTAssertEqual(Pref.autoTranscribeSetting, .never)
        Pref.autoTranscribeSetting = .askEachTime
        Pref.registerDefaults()
        XCTAssertEqual(Pref.autoTranscribeSetting, .askEachTime)
    }

    func testTitlesAndNotesTabLabel() {
        XCTAssertEqual(AutoTranscribe.allCases.map(\.title), ["Always", "Never", "Ask each time"])
        XCTAssertEqual(NotesTab.autoTranscribeLabel, "Transcribe meetings automatically")
        XCTAssertEqual(NotesTab.rows, ["Tell voices apart", "Check who spoke"])
    }

    func testAlwaysStartsOnReloadAndStopsAtTheEnd() throws {
        let event = DingEvent.test("now", startingIn: -60)
        let model = model(events: [event], setting: .always)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.reload()
        XCTAssertEqual(fake.launches.count, 1)
        fake.emitLine("{\"t\":\"warn\",\"code\":\"no-system-audio\"}")
        let content = RecordingControlContent.make(
            availability: model.recorder.availability, target: model.recordingTarget,
            phase: model.recorder.phase, warnings: model.recorder.warnings, now: Date())
        XCTAssertEqual(content.action, .stop)
        XCTAssertEqual(content.buttonTitle, "Stop transcribing")
        model.followMeetings(now: event.end.addingTimeInterval(1))
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    func testAlwaysDoesNotStartBeforeTheMeetingOrTwice() throws {
        let model = model(events: [.test("soon", startingIn: 300)], setting: .always)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.reload()
        XCTAssertEqual(fake.launches.count, 0)

        let running = self.model(events: [.test("now", startingIn: -60)], setting: .always)
        let runningFake = try XCTUnwrap(running.recorder.launcher as? FakeRecorderLauncher)
        running.reload()
        running.stopRecording()
        runningFake.exit(0)
        running.followMeetings()
        XCTAssertEqual(runningFake.launches.count, 1)
    }

    func testStartedByHandBeforeTheMeetingIsNotRestartedAfterAStop() throws {
        let event = DingEvent.test("soon", startingIn: 300)
        let model = model(events: [event], setting: .always)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.reload()
        model.startRecording()
        XCTAssertEqual(fake.launches.count, 1)
        model.followMeetings(now: event.start.addingTimeInterval(1))
        model.stopRecording()
        fake.exit(0)
        model.followMeetings(now: event.start.addingTimeInterval(40))
        XCTAssertEqual(fake.launches.count, 1)
    }

    func testNeverStartsNothingAndManualStillWorks() throws {
        let model = model(events: [.test("now", startingIn: -60)], setting: .never)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        var asked = false
        model.askToTranscribe = { _, _ in asked = true }
        model.reload()
        XCTAssertEqual(fake.launches.count, 0)
        XCTAssertFalse(asked)
        model.startRecording()
        XCTAssertEqual(fake.launches.count, 1)
    }

    func testAskYesStartsAndStopsAtTheEnd() throws {
        let event = DingEvent.test("now", startingIn: -60)
        let model = model(events: [event], setting: .askEachTime)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        var answer: (@MainActor (Bool) -> Void)?
        var asks = 0
        model.askToTranscribe = { _, reply in asks += 1; answer = reply }
        model.reload()
        model.followMeetings()
        XCTAssertEqual(asks, 1)
        XCTAssertEqual(fake.launches.count, 0)
        answer?(true)
        XCTAssertEqual(fake.launches.count, 1)
        model.followMeetings(now: event.end.addingTimeInterval(1))
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    private func emitChunk(_ fake: FakeRecorderLauncher, _ track: String, second: Int, sound: Bool) {
        let samples = [Float](repeating: sound ? 0.5 : 0, count: 16000)
        var data = Data("{\"t\":\"pcm\",\"track\":\"\(track)\",\"ms\":\(second * 1000),\"n\":\(samples.count)}\n".utf8)
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            data.append(Data(bytes: &bits, count: 4))
        }
        fake.emit(data)
    }

    func testAlwaysStopsThreeMinutesAfterTheOtherSideWentSilent() throws {
        let event = DingEvent.test("now", startingIn: -60)
        let model = model(events: [event], setting: .always)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.reload()
        emitChunk(fake, "them", second: 0, sound: true)
        for second in 1..<180 { emitChunk(fake, "them", second: second, sound: false) }
        XCTAssertNotEqual(model.recorder.phase, .stopping)
        emitChunk(fake, "them", second: 180, sound: false)
        XCTAssertEqual(model.recorder.phase, .stopping)
        XCTAssertEqual(fake.sent.last, "stop")
    }

    func testAskYesStopsWhenTheCallEnds() throws {
        let event = DingEvent.test("now", startingIn: -60)
        let model = model(events: [event], setting: .askEachTime)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        var answer: (@MainActor (Bool) -> Void)?
        model.askToTranscribe = { _, reply in answer = reply }
        model.reload()
        answer?(true)
        emitChunk(fake, "them", second: 0, sound: true)
        for second in 1...180 { emitChunk(fake, "them", second: second, sound: false) }
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    func testTranscribingStartedByHandIgnoresSilence() throws {
        let model = model(events: [.test("now", startingIn: -60)], setting: .never)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.startRecording()
        emitChunk(fake, "them", second: 0, sound: true)
        for second in 1...200 { emitChunk(fake, "them", second: second, sound: false) }
        XCTAssertNotEqual(model.recorder.phase, .stopping)
    }

    func testOtherSideNeverHeardIsNotStoppedBySilence() throws {
        let model = model(events: [.test("now", startingIn: -60)], setting: .always)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        model.reload()
        for second in 0..<300 { emitChunk(fake, "them", second: second, sound: false) }
        XCTAssertNotEqual(model.recorder.phase, .stopping)
    }

    func testExtendedMeetingKeepsTranscribingToTheNewEnd() throws {
        let event = DingEvent.test("now", startingIn: -60)
        var longer = event
        longer.end = event.end.addingTimeInterval(900)
        let calendar = FakeCalendar()
        calendar.stubEvents = [event]
        calendar.access = .granted
        Pref.autoTranscribeSetting = .always
        let model = AppModel.test(calendar: calendar)
        model.reload()
        calendar.stubEvents = [longer]
        model.reload()
        model.followMeetings(now: event.end.addingTimeInterval(1))
        XCTAssertNotEqual(model.recorder.phase, .stopping)
        model.followMeetings(now: longer.end.addingTimeInterval(1))
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    func testShortenedMeetingStopsAtTheNewEnd() throws {
        let event = DingEvent.test("now", startingIn: -60)
        var shorter = event
        shorter.end = event.end.addingTimeInterval(-900)
        let calendar = FakeCalendar()
        calendar.stubEvents = [event]
        calendar.access = .granted
        Pref.autoTranscribeSetting = .always
        let model = AppModel.test(calendar: calendar)
        model.reload()
        calendar.stubEvents = [shorter]
        model.reload()
        model.followMeetings(now: shorter.end.addingTimeInterval(1))
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    func testMeetingShortenedToAPastEndStopsOnReload() throws {
        let event = DingEvent.test("now", startingIn: -60)
        var ended = event
        ended.end = Date().addingTimeInterval(-1)
        let calendar = FakeCalendar()
        calendar.stubEvents = [event]
        calendar.access = .granted
        Pref.autoTranscribeSetting = .always
        let model = AppModel.test(calendar: calendar)
        model.reload()
        XCTAssertNotEqual(model.recorder.phase, .stopping)
        calendar.stubEvents = [ended]
        model.reload()
        XCTAssertEqual(model.recorder.phase, .stopping)
    }

    func testAskNoLeavesTheMeetingOff() throws {
        let model = model(events: [.test("now", startingIn: -60)], setting: .askEachTime)
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        var asks = 0
        model.askToTranscribe = { _, reply in asks += 1; reply(false) }
        model.reload()
        model.followMeetings()
        XCTAssertEqual(asks, 1)
        XCTAssertEqual(fake.launches.count, 0)
    }
}
