import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindAutoTranscribeTests: IsolatedDefaultsTestCase {
    private func model(events: [DingEvent]) -> AppModel {
        let calendar = FakeCalendar()
        calendar.stubEvents = events
        calendar.access = .granted
        return AppModel.test(calendar: calendar)
    }

    private func launcher(_ model: AppModel) throws -> FakeRecorderLauncher {
        try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
    }

    func testSettingOffersThreeChoicesAndDefaultsToNever() {
        XCTAssertEqual(AutoTranscribe.allCases.map(\.title), ["Always", "Never", "Ask each time"],
                       "Expected the three choices in order, but got \(AutoTranscribe.allCases.map(\.title))")
        XCTAssertEqual(Pref.autoTranscribeSetting, .never, "Expected a fresh install to be set to Never")
        XCTAssertEqual(Pref.Default.autoTranscribe, .never)
        XCTAssertEqual(NotesTab.autoTranscribeLabel, "Transcribe meetings automatically")
    }

    func testChoiceSurvivesRelaunch() {
        Pref.autoTranscribeSetting = .askEachTime
        Pref.registerDefaults()
        XCTAssertEqual(Pref.autoTranscribeSetting, .askEachTime, "Expected the chosen setting to survive registering defaults again")
        XCTAssertEqual(suite.string(forKey: "autoTranscribe"), "askEachTime", "Expected the choice stored in the defaults")
        Pref.autoTranscribeSetting = .always
        XCTAssertEqual(Pref.autoTranscribeSetting, .always, "Expected Always to be read back")
    }

    func testMeetingsLabelSaysTranscribing() {
        XCTAssertEqual(MeetingsView.transcribingLabel, "Transcribing")
    }

    func testAlwaysStartsAtMeetingStartAndStopsAtItsEnd() throws {
        Pref.autoTranscribeSetting = .always
        let soon = DingEvent.test("soon", startingIn: 300)
        let m = model(events: [soon])
        m.reload()
        let fake = try launcher(m)
        XCTAssertEqual(fake.launches.count, 0, "Expected nothing to start in the 15 minutes before the meeting")
        let m2 = model(events: [.test("now", startingIn: -60)])
        m2.reload()
        let fake2 = try launcher(m2)
        XCTAssertEqual(fake2.launches.count, 1, "Expected transcribing to start by itself when the meeting is on")
        fake2.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let content = RecordingControlContent.make(availability: .available, target: m2.recordingTarget, phase: m2.recorder.phase,
                                                   warnings: m2.recorder.warnings, now: Date())
        XCTAssertEqual(content.action, .stop)
        XCTAssertEqual(content.buttonTitle, "Stop transcribing")
        XCTAssertTrue(content.caption?.hasPrefix("Transcribing ") == true, "Expected the running caption, got \(content.caption ?? "nil")")
        m2.followMeetings(now: Date())
        XCTAssertEqual(fake2.launches.count, 1, "Expected one start per meeting")
        let end = try XCTUnwrap(m2.recorder.event?.end)
        m2.followMeetings(now: end)
        XCTAssertEqual(m2.recorder.phase, .stopping, "Expected transcribing to stop by itself when the meeting ends")
    }

    func testNeverStartsNothingAndManualStillWorks() throws {
        Pref.autoTranscribeSetting = .never
        let m = model(events: [.test("now", startingIn: -60)])
        var asked = 0
        m.askToTranscribe = { _, _ in asked += 1 }
        m.reload()
        m.followMeetings(now: Date())
        let fake = try launcher(m)
        XCTAssertEqual(fake.launches.count, 0, "Expected nothing to start by itself under Never")
        XCTAssertEqual(asked, 0, "Expected no question under Never")
        m.startRecording()
        XCTAssertEqual(fake.launches.count, 1, "Expected a manual start to work")
        m.stopRecording()
        XCTAssertEqual(m.recorder.phase, .stopping)
    }

    func testAskEachTimeYesStartsAndStopsAtEnd() throws {
        Pref.autoTranscribeSetting = .askEachTime
        let m = model(events: [.test("now", startingIn: -60)])
        var answers: [@MainActor (Bool) -> Void] = []
        var asked: [String] = []
        m.askToTranscribe = { event, answer in asked.append(event.id); answers.append(answer) }
        m.reload()
        m.followMeetings(now: Date())
        let fake = try launcher(m)
        XCTAssertEqual(asked, ["now"], "Expected one question for the meeting that started")
        XCTAssertEqual(fake.launches.count, 0, "Expected nothing to start before the answer")
        answers.first?(true)
        XCTAssertEqual(fake.launches.count, 1, "Expected yes to start transcribing")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let end = try XCTUnwrap(m.recorder.event?.end)
        m.followMeetings(now: end)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected transcribing to stop when the meeting ends after yes")
    }

    func testAskEachTimeNoLeavesItOff() throws {
        Pref.autoTranscribeSetting = .askEachTime
        let m = model(events: [.test("now", startingIn: -60)])
        var answers: [@MainActor (Bool) -> Void] = []
        m.askToTranscribe = { _, answer in answers.append(answer) }
        m.reload()
        m.followMeetings(now: Date())
        XCTAssertEqual(answers.count, 1, "Expected a question when the meeting started")
        answers.first?(false)
        m.followMeetings(now: Date())
        let fake = try launcher(m)
        XCTAssertEqual(fake.launches.count, 0, "Expected no transcribing after no")
        XCTAssertEqual(answers.count, 1, "Expected no second question for the same meeting")
        m.startRecording()
        XCTAssertEqual(fake.launches.count, 1, "Expected a manual start to still work after no")
    }

    func testManualStopIsNotRestartedUnderAlways() throws {
        Pref.autoTranscribeSetting = .always
        let m = model(events: [.test("now", startingIn: -60)])
        m.reload()
        let fake = try launcher(m)
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        XCTAssertEqual(fake.launches.count, 1, "Expected the automatic start")
        m.stopRecording()
        fake.exit(0)
        m.followMeetings(now: Date())
        XCTAssertEqual(fake.launches.count, 1, "Expected a meeting stopped by hand not to restart")
    }
}
