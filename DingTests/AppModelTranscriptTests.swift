import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// Recording through the model leaves its transcript in the Meetings list and on disk.
@MainActor
final class AppModelTranscriptTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelTranscriptTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func model(speech: FakeSpeechTranscriber = FakeSpeechTranscriber()) throws -> (AppModel, FakeRecorderLauncher, FakeSpeechTranscriber) {
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let launcher = FakeRecorderLauncher()
        let recorder = MeetingRecorder(launcher: launcher, root: root, speech: speech)
        let model = AppModel.test(calendar: calendar, recorder: recorder, speech: speech,
                                  meetings: MeetingsModel(store: MeetingStore(root: root)))
        model.reload()
        return (model, launcher, speech)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done())
    }

    private func record(_ model: AppModel, _ launcher: FakeRecorderLauncher, _ speech: FakeSpeechTranscriber, text: String) async throws {
        let before = speech.sessions.count
        model.startRecording()
        try await wait { speech.sessions.count == before + 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        speech.sessions[before].say([TranscriptLine(startMs: 0, endMs: 100, track: speech.sessions[before].track, text: text)])
        speech.sessions[before + 1].say([TranscriptLine(startMs: 200, endMs: 300, track: speech.sessions[before + 1].track, text: text + "!")])
        let files = try XCTUnwrap(model.recorder.files)
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
        let count = model.meetings.records.filter(\.isFinal).count
        model.stopRecording()
        launcher.exit(0)
        try await wait { model.meetings.records.filter(\.isFinal).count == count + 1 }
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.me.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.them.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.directory.appendingPathComponent("meeting.json").path))
    }

    func testARecordingLeavesOneSavedMeeting() async throws {
        let (model, launcher, speech) = try model()
        XCTAssertTrue(model.recorder.speech === speech)
        try await record(model, launcher, speech, text: "hello")
        XCTAssertEqual(model.meetings.records.count, 1)
        XCTAssertEqual(model.meetings.records[0].lines.count, 2)
        XCTAssertTrue(model.meetings.records[0].isFinal)
        XCTAssertEqual(MeetingStore(root: root).load(), model.meetings.records)
    }

    func testTheSameMeetingTwiceGivesTwoEntries() async throws {
        let (model, launcher, speech) = try model()
        try await record(model, launcher, speech, text: "one")
        try await record(model, launcher, speech, text: "two")
        XCTAssertEqual(model.meetings.records.count, 2)
        XCTAssertEqual(Set(model.meetings.records.map { $0.lines[0].text }), ["one", "two"])
    }

    func testStoredMeetingsListNewestFirst() throws {
        let store = MeetingStore(root: root)
        for (id, at) in [("old", 100.0), ("new", 900.0)] {
            try store.save(MeetingRecord(id: id, eventID: id, title: id, start: Date(timeIntervalSince1970: at), end: Date(timeIntervalSince1970: at + 60)))
        }
        XCTAssertEqual(MeetingsModel(store: store).records.map(\.id), ["new", "old"])
    }

    func testAMeetingLeftUnfinishedByACrashIsFinalAtLaunch() throws {
        let store = MeetingStore(root: root)
        try store.save(MeetingRecord(id: "cut", eventID: "cut", title: "cut", start: Date(timeIntervalSince1970: 100),
                                     end: Date(timeIntervalSince1970: 160), isFinal: false))
        let model = AppModel.test(meetings: MeetingsModel(store: store))
        XCTAssertEqual(model.meetings.records.map(\.isFinal), [true])
        XCTAssertEqual(store.load().map(\.isFinal), [true])
    }

    func testMeetingsWindowAndMenuButtonBuild() async throws {
        let (model, launcher, speech) = try model()
        model.access = .granted
        func render<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
        render(MeetingsView(model: model))
        render(MenuContentView(model: model))
        model.startRecording()
        try await wait { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        try await wait { model.meetings.records.count == 1 }
        model.meetings.selectedID = model.meetings.records[0].id
        render(MeetingsView(model: model))
        render(MenuContentView(model: model))
        render(MeetingsButton())
    }
}
