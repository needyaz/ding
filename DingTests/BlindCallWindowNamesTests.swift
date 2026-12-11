import XCTest
import DingCore
@testable import Ding

@MainActor
private final class FakeWindowReader: CallWindowReading {
    var isTrusted: Bool
    nonisolated(unsafe) var snapshot: CallWindowSnapshot?
    nonisolated(unsafe) private(set) var reads = 0
    init(trusted: Bool) { isTrusted = trusted }
    func requestAccess() {}
    nonisolated func read(service: MeetingService) -> CallWindowSnapshot? {
        reads += 1
        return snapshot
    }
}

@MainActor
final class BlindCallWindowNamesTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindCallNames-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func wait(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "Expected \(what) within three seconds")
    }

    private func window(speaking: String?) -> CallWindowSnapshot {
        CallWindowSnapshot(participants: ["Ana", "Ben", "Me"], speaking: speaking, ownName: "Me")
    }

    /// Records a meeting: Speaker 1 talks 0-5 s and 10-15 s, Speaker 2 talks 5.5-9.5 s and 16-20 s.
    /// `readings` are (atMs, who is highlighted) taken while it records.
    private func meeting(reader: FakeWindowReader, readings: [(Int, String)]) async throws -> (AppModel, String) {
        let speech = FakeSpeechTranscriber()
        let launcher = FakeRecorderLauncher()
        let calendar = FakeCalendar()
        calendar.stubEvents = [.test("now", startingIn: -60)]
        calendar.access = .granted
        let meetings = MeetingsModel(store: MeetingStore(root: root))
        let audio = FakeThemAudio()
        let spans: [(Int, Int, Int)] = [(0, 0, 5000), (1, 5500, 9500), (0, 10_000, 15_000), (1, 16_000, 20_000)]
        for (voice, s, e) in spans { audio.add(voice: voice, startMs: s, endMs: e) }
        let voices = MeetingVoices(embedder: { FakeVoiceEmbedder() }, audio: audio,
                                   isEnabled: { Pref.defaults.bool(forKey: Pref.tellVoicesApart) },
                                   store: MeetingVoiceStore(meetings: meetings))
        let model = AppModel(calendar: calendar, notifier: FakeNotifier(),
                             recorder: MeetingRecorder(launcher: launcher, root: root, speech: speech),
                             meetings: meetings, speech: speech, voices: voices,
                             checkNotifier: CheckNotifier(notifier: FakeCheckNotifier(), setting: { Pref.checkWhoSpokeSetting }),
                             voiceMemory: VoiceMemoryService(store: InMemoryVoiceStore(), access: FakeMeetingVoiceAccess(),
                                                             preferences: Preferences()),
                             callWindow: reader)
        model.presentMeetings = {}
        model.startsControlServer = false
        model.reload()
        model.startRecording()
        await wait("two speech sessions") { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let files = try XCTUnwrap(model.recorder.files, "Expected a run folder")
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
        for (at, who) in readings {
            reader.snapshot = window(speaking: who)
            await model.readCallWindow(atMs: at)
        }
        speech.sessions[1].say(spans.map { TranscriptLine(startMs: $0.1, endMs: $0.2, track: .them, text: "t\($0.1)") })
        model.stopRecording()
        launcher.exit(0)
        await wait("the voice work to finish") { voices.endedCount == 1 }
        let id = try XCTUnwrap(meetings.records.first?.id, "Expected a saved meeting")
        await wait("two numbered voices") { model.speakers(meetingID: id).filter { !$0.isMe }.count == 2 }
        return (model, id)
    }

    private func themLabels(_ model: AppModel, _ id: String) -> [String] {
        model.speakers(meetingID: id).filter { !$0.isMe }.map(\.label)
    }

    func testVoicesAreNamedFromTheCallWindow() async throws {
        let reader = FakeWindowReader(trusted: true)
        let (model, id) = try await meeting(reader: reader, readings: [
            (1000, "Ana"), (2000, "Ana"), (12_000, "Ana"), (6000, "Ben"), (7000, "Ben"), (17_000, "Ben")])
        await wait("the names from the call window") { self.themLabels(model, id) == ["Ana", "Ben"] }
        let speakers = model.speakers(meetingID: id).filter { !$0.isMe }
        XCTAssertEqual(speakers.map(\.name), ["Ana", "Ben"], "Expected Speaker 1 to be Ana and Speaker 2 Ben, got \(speakers.map(\.label))")
        XCTAssertTrue(speakers.allSatisfy { !$0.isGuess && !$0.isUserSet }, "Expected names from the window to be neither guesses nor user set")
        XCTAssertNotNil(model.meetings.records.first?.callReadings, "Expected the readings to be kept with the meeting")
        XCTAssertGreaterThan(reader.reads, 0)
    }

    func testAVoiceWithNoClearLeaderKeepsItsName() async throws {
        let reader = FakeWindowReader(trusted: true)
        let (model, id) = try await meeting(reader: reader, readings: [
            (1000, "Ana"), (2000, "Ana"), (6000, "Ben"), (7000, "Ana")])
        await wait("Speaker 1 to be named") { self.themLabels(model, id).first == "Ana" }
        XCTAssertEqual(themLabels(model, id), ["Ana", "Speaker 2"],
                       "Expected Ana for the clear leader and Speaker 2 unchanged, got \(themLabels(model, id))")
    }

    func testANameFixedByHandIsNotReplaced() async throws {
        let reader = FakeWindowReader(trusted: true)
        let (model, id) = try await meeting(reader: reader, readings: [(1000, "Ana"), (2000, "Ana"), (6000, "Ben"), (7000, "Ben")])
        await wait("the names from the call window") { self.themLabels(model, id) == ["Ana", "Ben"] }
        model.nameSpeaker("2", as: "Zed", meetingID: id)
        XCTAssertEqual(themLabels(model, id), ["Ana", "Zed"], "Expected the hand-set name to stay, got \(themLabels(model, id))")
    }

    func testWithoutAccessibilityNothingIsReadAndTranscriptsAreAsToday() async throws {
        let off = FakeWindowReader(trusted: false)
        let (model, id) = try await meeting(reader: off, readings: [(1000, "Ana"), (6000, "Ben")])
        XCTAssertEqual(off.reads, 0, "Expected no reading while Accessibility is not allowed")
        XCTAssertNil(model.meetings.records.first?.callReadings, "Expected no readings kept without the permission")
        XCTAssertEqual(themLabels(model, id), ["Speaker 1", "Speaker 2"], "Expected the usual names without the permission")

        let on = FakeWindowReader(trusted: true)
        _ = try await meeting(reader: on, readings: [(1000, "Ana")])
        XCTAssertGreaterThan(on.reads, 0, "Expected a reading to be taken once Accessibility is allowed")
    }
}
