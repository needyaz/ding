import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// The voice work through the model: the audio stays until it is done, the setting turns it off, the window shows it.
@MainActor
final class VoiceFlowTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!
    private struct Boom: Error {}

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceFlowTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done())
    }

    /// Records a meeting through the model with the other side saying one line; returns what the voice work saw of the audio.
    private func record(embedder: FakeVoiceEmbedder) async throws -> (model: AppModel, store: FakeVoiceStore, files: MeetingFiles, seen: [Bool]) {
        let store = FakeVoiceStore()
        store.lines = [TranscriptLine(startMs: 200, endMs: 3200, track: .them, text: "hi")]
        let audio = FakeThemAudio()
        audio.add(voice: 1, startMs: 0, endMs: 5000)
        let speech = FakeSpeechTranscriber()
        let launcher = FakeRecorderLauncher()
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let voices = MeetingVoices(embedder: { embedder }, audio: audio,
                                   isEnabled: { Pref.defaults.bool(forKey: Pref.tellVoicesApart) }, store: store)
        let model = AppModel.test(calendar: calendar, recorder: MeetingRecorder(launcher: launcher, root: root, speech: speech),
                                  speech: speech, meetings: MeetingsModel(store: MeetingStore(root: root)), voices: voices)
        model.reload()
        model.startRecording()
        try await wait { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let files = try XCTUnwrap(model.recorder.files)
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
        let themAudio = files.them
        let seen = Seen()
        embedder.onEmbed = { seen.add(FileManager.default.fileExists(atPath: themAudio.path)) }
        speech.sessions[1].say([TranscriptLine(startMs: 200, endMs: 3200, track: .them, text: "hi")])
        model.stopRecording()
        launcher.exit(0)
        try await wait { voices.endedCount == 1 }
        try await wait { !FileManager.default.fileExists(atPath: files.them.path) }
        return (model, store, files, seen.values)
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Bool] = []
        func add(_ v: Bool) { lock.lock(); all.append(v); lock.unlock() }
        var values: [Bool] { lock.lock(); defer { lock.unlock() }; return all }
    }

    func testTheAudioStaysWhileTheVoiceWorkReadsItAndGoesAfter() async throws {
        let result = try await record(embedder: FakeVoiceEmbedder())
        XCTAssertFalse(result.seen.isEmpty)
        XCTAssertTrue(result.seen.allSatisfy { $0 }, "the audio was there for every print")
        XCTAssertEqual(result.model.voices.status, .idle)
        XCTAssertEqual(result.store.lines[0].speakerNumber, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.files.me.path))
    }

    func testTheAudioGoesAlsoWhenTheVoiceWorkFails() async throws {
        let embedder = FakeVoiceEmbedder()
        embedder.error = Boom()
        let result = try await record(embedder: embedder)
        XCTAssertEqual(result.model.voices.status, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.files.them.path))
    }

    func testTheSettingDefaultsOnAndOffTurnsTheWorkOff() async throws {
        XCTAssertTrue(Pref.defaults.bool(forKey: Pref.tellVoicesApart))
        XCTAssertTrue(Pref.Default.tellVoicesApart)
        Pref.defaults.set(false, forKey: Pref.tellVoicesApart)
        let embedder = FakeVoiceEmbedder()
        let result = try await record(embedder: embedder)
        XCTAssertEqual(embedder.embedCount, 0)
        XCTAssertNil(result.store.lines[0].speakerNumber)
        XCTAssertEqual(result.model.voices.status, .idle)
    }

    func testTheRealVoiceWorkHasNoEmbedderSoNothingRuns() async throws {
        let model = AppModel(calendar: InertCalendar(), notifier: InertNotifier(),
                             recorder: MeetingRecorder(launcher: FakeRecorderLauncher(), root: nil),
                             meetings: MeetingsModel(store: MeetingStore(root: nil)), speech: FakeSpeechTranscriber())
        await model.voices.meetingEnded()
        XCTAssertEqual(model.voices.status, .idle)
    }

    func testTheMeetingsWindowShowsLabelsAndTheStatusLine() {
        let model = AppModel.test()
        model.meetings.upsert(MeetingRecord(
            id: "m", eventID: "m", title: "M", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 600),
            lines: [TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "one", speakerNumber: 1),
                    TranscriptLine(startMs: 3000, endMs: 6000, track: .them, text: "two", speakerNumber: 2),
                    TranscriptLine(startMs: 6000, endMs: 7000, track: .them, text: "three"),
                    TranscriptLine(startMs: 7000, endMs: 8000, track: .me, text: "mine")], isFinal: true))
        model.meetings.selectedID = "m"
        XCTAssertEqual(model.meetings.content().transcriptRows,
                       ["0:00 Speaker 1: one", "0:03 Speaker 2: two", "0:06 Speaker 1: three", "0:07 You: mine"])
        let host = NSHostingView(rootView: MeetingsView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }

    func testTheNotesTabHasTheSwitchOnByDefault() {
        XCTAssertEqual(SettingsTab.allCases.last, .notes)
        XCTAssertEqual(NotesTab.rows, ["Tell voices apart", "Check who spoke"])
        let host = NSHostingView(rootView: SettingsView(model: .test(), initialTab: .notes))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 440)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }

    func testStoredPrintsAndNumbersSurviveTheRecorderSavingAgain() throws {
        let store = MeetingStore(root: root)
        let meetings = MeetingsModel(store: store)
        let line = TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "x")
        meetings.upsert(MeetingRecord(id: "m", eventID: "m", title: "M", start: Date(), end: Date(), lines: [line]))
        let voiceStore = MeetingVoiceStore(meetings: meetings)
        voiceStore.meetingID = "m"
        try voiceStore.setPrints([VoicePrint(values: [1, 0])], lineID: line.id)
        try voiceStore.setSpeakerNumber(2, lineID: line.id)
        meetings.upsert(MeetingRecord(id: "m", eventID: "m", title: "M", start: Date(), end: Date(), lines: [line], isFinal: true))
        let saved = try XCTUnwrap(MeetingsModel(store: store).records.first)
        XCTAssertEqual(saved.lines[0].speakerNumber, 2)
        XCTAssertEqual(saved.lines[0].prints, [VoicePrint(values: [1, 0])])
        XCTAssertTrue(saved.isFinal)
    }
}
