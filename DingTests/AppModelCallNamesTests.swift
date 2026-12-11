import XCTest
import DingCore
@testable import Ding

/// A fake window: what it shows now, and how often it was read.
@MainActor
final class FakeCallWindow: CallWindowReading {
    var isTrusted = true
    nonisolated(unsafe) var snapshot: CallWindowSnapshot? = CallWindowSnapshot(participants: ["Ana", "Ben"])
    nonisolated(unsafe) private(set) var reads = 0
    /// When set, a read waits on it, as a call app that is slow to answer would.
    nonisolated(unsafe) var gate: DispatchSemaphore?
    nonisolated(unsafe) private(set) var readOnMainThread: Bool?
    private(set) var accessRequests = 0

    func requestAccess() { accessRequests += 1 }

    func read(service: MeetingService) -> CallWindowSnapshot? {
        reads += 1
        return snapshot
    }

    /// The timed loop's reading: the closure waits on the gate, as a slow call app would, and notes its thread.
    func scan(service: MeetingService) -> @Sendable () -> CallWindowSnapshot? {
        { [self] in
            reads += 1
            readOnMainThread = Thread.isMainThread
            gate?.wait()
            return snapshot
        }
    }
}

/// Voices named from the call window when the meeting ends, reached by recording through the model.
@MainActor
final class AppModelCallNamesTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelCallNamesTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func model(window: FakeCallWindow, link: Bool = true) -> (AppModel, FakeRecorderLauncher, FakeSpeechTranscriber) {
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60, link: link)]
        calendar.access = .granted
        let speech = FakeSpeechTranscriber()
        let launcher = FakeRecorderLauncher()
        let model = AppModel.test(calendar: calendar,
                                  recorder: MeetingRecorder(launcher: launcher, root: root, speech: speech), speech: speech,
                                  meetings: MeetingsModel(store: MeetingStore(root: root)), callWindow: window)
        model.reload()
        return (model, launcher, speech)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done())
    }

    private func them(_ start: Int, _ number: Int) -> TranscriptLine {
        TranscriptLine(startMs: start, endMs: start + 1000, track: .them, text: "words \(start)", speakerNumber: number)
    }

    /// Records two voices, reading the window as `readings` says, and returns the meeting's id once it is final.
    private func record(_ model: AppModel, _ launcher: FakeRecorderLauncher, _ speech: FakeSpeechTranscriber,
                        window: FakeCallWindow, readings: [(Int, String)], whileRecording: () async throws -> Void = {}) async throws -> String {
        model.startRecording()
        try await wait { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        speech.sessions[1].say([them(1000, 1), them(3000, 2)])
        for (at, name) in readings {
            window.snapshot = CallWindowSnapshot(participants: ["Ana", "Ben"], speaking: name)
            model.readCallWindow(atMs: at)
        }
        try await whileRecording()
        let id = try XCTUnwrap(model.recorder.current?.id)
        let files = try XCTUnwrap(model.recorder.files)
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
        model.stopRecording()
        launcher.exit(0)
        try await wait { model.meetings.records.first { $0.id == id }?.isFinal == true }
        try await wait { !FileManager.default.fileExists(atPath: files.them.path) }
        return id
    }

    func testVoicesTakeTheNamesHighlightedWhileTheySpoke() async throws {
        let window = FakeCallWindow()
        let (model, launcher, speech) = model(window: window)
        let id = try await record(model, launcher, speech, window: window,
                                  readings: [(1200, "Ana"), (1600, "Ana"), (3300, "Ben")])
        let speakers = model.speakers(meetingID: id)
        XCTAssertEqual(speakers.first { $0.id == "1" }?.name, "Ana")
        XCTAssertEqual(speakers.first { $0.id == "2" }?.name, "Ben")
        XCTAssertEqual(speakers.first { $0.id == "1" }?.isGuess, false)
        XCTAssertEqual(speakers.first { $0.id == "1" }?.isUserSet, false)
        XCTAssertEqual(MeetingStore(root: root).load().first { $0.id == id }?.callReadings?.count, 3)
    }

    func testAVoiceWithNoClearLeaderKeepsItsName() async throws {
        let window = FakeCallWindow()
        let (model, launcher, speech) = model(window: window)
        let id = try await record(model, launcher, speech, window: window,
                                  readings: [(1200, "Ana"), (1600, "Ben"), (3300, "Ben")])
        let speakers = model.speakers(meetingID: id)
        XCTAssertNil(speakers.first { $0.id == "1" }?.name)
        XCTAssertEqual(speakers.first { $0.id == "2" }?.name, "Ben")
    }

    func testANameFixedByHandIsNotReplaced() async throws {
        let window = FakeCallWindow()
        let (model, launcher, speech) = model(window: window)
        var meetingID = ""
        let id = try await record(model, launcher, speech, window: window, readings: [(1200, "Ana"), (3300, "Ben")]) {
            meetingID = model.recorder.current?.id ?? ""
            // The user names a voice they can see in the transcript saved so far.
            try await self.wait { model.speakers(meetingID: meetingID).contains { $0.id == "1" } }
            model.nameSpeaker("1", as: "Annabel", meetingID: meetingID)
        }
        XCTAssertEqual(id, meetingID)
        let speakers = model.speakers(meetingID: id)
        XCTAssertEqual(speakers.first { $0.id == "1" }?.name, "Annabel")
        XCTAssertEqual(speakers.first { $0.id == "2" }?.name, "Ben")
    }

    func testTheUsersOwnNameIsNeverGivenToAVoice() async throws {
        let window = FakeCallWindow()
        let (model, launcher, speech) = model(window: window)
        model.startRecording()
        try await wait { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        speech.sessions[1].say([them(1000, 1)])
        window.snapshot = CallWindowSnapshot(participants: ["Ana", "Ben"], speaking: "Ben", ownName: "ben")
        model.readCallWindow(atMs: 1500)
        let id = try XCTUnwrap(model.recorder.current?.id)
        let files = try XCTUnwrap(model.recorder.files)
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
        model.stopRecording()
        launcher.exit(0)
        try await wait { model.meetings.records.first { $0.id == id }?.isFinal == true }
        XCTAssertNil(model.speakers(meetingID: id).first { $0.id == "1" }?.name)
    }

    func testWithoutPermissionNothingIsReadAndTheRecordIsAsBefore() async throws {
        let window = FakeCallWindow()
        window.isTrusted = false
        let (model, launcher, speech) = model(window: window)
        let id = try await record(model, launcher, speech, window: window, readings: [(1200, "Ana"), (3300, "Ben")])
        XCTAssertEqual(window.reads, 0)
        XCTAssertNil(model.meetings.records.first { $0.id == id }?.callReadings)
        XCTAssertNil(model.speakers(meetingID: id).first { $0.id == "1" }?.name)
    }

    func testOnlyZoomAndTeamsMeetingsBeingTranscribedAreRead() async throws {
        let window = FakeCallWindow()
        let (model, launcher, _) = model(window: window, link: false)
        model.readCallWindow(atMs: 0)  // not transcribing
        model.startRecording()
        model.readCallWindow(atMs: 0)  // no meeting link
        XCTAssertEqual(window.reads, 0)
        model.stopRecording()
        launcher.exit(0)
    }

    func testTheWindowIsReadOffTheMainActor() async throws {
        let window = FakeCallWindow()
        let gate = DispatchSemaphore(value: 0)
        window.gate = gate
        let (model, launcher, speech) = model(window: window)
        model.startRecording()
        try await wait { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let reading = Task { await model.readCallWindowOffMain() }
        try await wait { window.reads == 1 }
        // The read is still waiting on the call app; the main actor runs other work meanwhile.
        var didOtherWork = false
        await MainActor.run { didOtherWork = true }
        XCTAssertTrue(didOtherWork)
        gate.signal()
        try await wait { model.meetings.records.first?.callReadings?.count == 1 }
        await reading.value
        XCTAssertEqual(window.readOnMainThread, false)
        model.stopRecording()
        launcher.exit(0)
    }

    func testTheWindowIsReadEveryIntervalNeverAtOnce() async throws {
        let window = FakeCallWindow()
        let (model, _, _) = model(window: window)
        model.startRecording()
        let started = Date()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(window.reads, 0)
        let deadline = started.addingTimeInterval(AppModel.callReadInterval * 3)
        while window.reads == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThanOrEqual(window.reads, 1)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), AppModel.callReadInterval * 0.9)
        model.stopRecording()
    }

    func testTheSettingIsDrawnOnlyWithAReader() {
        XCTAssertFalse(NotesTab().showsCallNames)
        XCTAssertTrue(NotesTab(callWindow: FakeCallWindow()).showsCallNames)
        XCTAssertEqual(NotesTab.callNamesLabel, "Names from the call window")
        XCTAssertFalse(NotesTab.rows.contains(NotesTab.callNamesLabel))
        XCTAssertFalse(AppInfo.isDownloadBuild)
        XCTAssertNil(AppModel.test().callWindow)
    }
}
