import XCTest
import DingCore
@testable import Ding

@MainActor
final class AppModelCheckTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!
    private var model: AppModel!

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelCheckTests-\(UUID().uuidString)")
            model = AppModel.test(meetings: MeetingsModel(store: MeetingStore(root: root)))
            var lines = [
                TranscriptLine(startMs: 0, endMs: 10, track: .me, text: "hello"),
                TranscriptLine(startMs: 20, endMs: 30, track: .them, text: "hi, I'm Sam", speakerNumber: 1),
                TranscriptLine(startMs: 40, endMs: 50, track: .them, text: "and me", speakerNumber: 2),
                TranscriptLine(startMs: 60, endMs: 70, track: .them, text: "again", speakerNumber: 2),
            ]
            lines[0].speakerID = "me"
            model.meetings.upsert(MeetingRecord(
                id: "m", eventID: "e", title: "Weekly sync", start: Date(timeIntervalSince1970: 1000),
                end: Date(timeIntervalSince1970: 2000), invitees: [Invitee(name: "Sam Jones", email: nil)],
                lines: lines, isFinal: true))
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            model = nil
            try? FileManager.default.removeItem(at: root)
        }
        super.tearDown()
    }

    private func shownLabels() -> [String] {
        model.meetings.selectedID = "m"
        return model.meetings.content().transcriptLines.map(\.speaker.text)
    }

    func testOpenCheckSelectsTheMeetingAndOpensTheWindow() {
        var opened = 0
        model.presentMeetings = { opened += 1 }
        model.openCheck(meetingID: "m")
        XCTAssertEqual(model.checkSheetMeetingID, "m")
        XCTAssertEqual(model.meetings.selectedID, "m")
        XCTAssertEqual(opened, 1)
    }

    func testClosingTheSheetChangesNothing() {
        let before = shownLabels()
        let speakers = model.speakers(meetingID: "m")
        model.openCheck(meetingID: "m")
        model.closeCheck()
        XCTAssertNil(model.checkSheetMeetingID)
        XCTAssertEqual(shownLabels(), before)
        XCTAssertEqual(model.speakers(meetingID: "m"), speakers)
        XCTAssertTrue(MeetingStore(root: root).knownNames().isEmpty)
    }

    func testConfirmingOneRowLeavesTheOthers() {
        XCTAssertEqual(shownLabels(), ["You", "Sam Jones?", "Speaker 2", "Speaker 2"])
        model.confirmSpeaker("1", meetingID: "m")
        XCTAssertEqual(shownLabels(), ["You", "Sam Jones", "Speaker 2", "Speaker 2"])
        let stored = MeetingStore(root: root).load().first?.speakers
        XCTAssertEqual(stored?.first { $0.id == "1" }?.isUserSet, true)
        XCTAssertEqual(stored?.first { $0.id == "2" }?.isUserSet, false)
    }

    func testAPickedNameIsAppliedToAllLinesAndStored() {
        model.nameSpeaker("2", as: "Kim", meetingID: "m")
        XCTAssertEqual(shownLabels(), ["You", "Sam Jones?", "Kim", "Kim"])
        let reread = MeetingStore(root: root).load().first
        XCTAssertEqual(reread?.speakers?.first { $0.id == "2" }?.label, "Kim")
        XCTAssertEqual(MeetingStore(root: root).knownNames(), ["Kim"])
    }

    func testMergeAndSplitAreStored() {
        model.splitSpeaker("2", atLine: 3, meetingID: "m")
        XCTAssertEqual(shownLabels(), ["You", "Sam Jones?", "Speaker 2", "Speaker 3"])
        model.mergeSpeaker("3", into: "1", meetingID: "m")
        XCTAssertEqual(shownLabels(), ["You", "Sam Jones?", "Speaker 2", "Sam Jones?"])
        XCTAssertEqual(MeetingStore(root: root).load().first?.lines.map(\.speakerID), ["me", "1", "2", "1"])
    }

    func testARecordingThatBecomesFinalAsksOnce() async throws {
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let launcher = FakeRecorderLauncher()
        let speech = FakeSpeechTranscriber()
        let fake = FakeCheckNotifier()
        let recording = AppModel.test(
            calendar: calendar, recorder: MeetingRecorder(launcher: launcher, root: root, speech: speech), speech: speech,
            meetings: MeetingsModel(store: MeetingStore(root: root)),
            checkNotifier: CheckNotifier(notifier: fake, setting: { Pref.checkWhoSpokeSetting }))
        recording.reload()
        recording.startRecording()
        for _ in 0..<500 where speech.sessions.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(speech.sessions.count, 2)
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        for session in speech.sessions {
            session.say([TranscriptLine(startMs: 0, endMs: 100, track: session.track, text: "hello")])
        }
        let finals = recording.meetings.records.filter(\.isFinal).count
        recording.stopRecording()
        launcher.exit(0)
        for _ in 0..<500 where recording.meetings.records.filter(\.isFinal).count == finals {
            try await Task.sleep(for: .milliseconds(10))
        }
        let final = try XCTUnwrap(recording.meetings.records.first { $0.isFinal && $0.id != "m" })
        XCTAssertEqual(fake.posted.map(\.meetingID), [final.id])
        XCTAssertEqual(fake.posted.map(\.title), ["Check who spoke in Event now"])
    }

    func testMeetingFinishedIsPostedWhenLabelsAreUnsure() {
        let fake = FakeCheckNotifier()
        let notifier = CheckNotifier(notifier: fake, setting: { .onlyWhenUnsure })
        notifier.meetingFinished(meetingID: "m", meetingTitle: "Weekly sync", speakers: model.speakers(meetingID: "m"))
        XCTAssertEqual(fake.posted.count, 1)
    }
}
