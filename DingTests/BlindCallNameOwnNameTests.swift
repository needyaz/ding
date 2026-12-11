import XCTest
import DingCore
@testable import Ding

@MainActor
private final class OwnNameWindowReader: CallWindowReading {
    var isTrusted = true
    var snapshot: CallWindowSnapshot?
    func requestAccess() {}
    func read(service: MeetingService) -> CallWindowSnapshot? { snapshot }
}

@MainActor
final class BlindCallNameOwnNameTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindOwnName-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func wait(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "Expected \(what) within three seconds")
    }

    func testCallNamingNeverGivesTheUsersNameEvenWithoutAnOwnMarkedRow() {
        let lines = [TranscriptLine(startMs: 0, endMs: 4000, track: .them, text: "x", speakerID: "1")]
        let readings = [1000, 2000, 3000].map {
            CallReading(atMs: $0, window: CallWindowSnapshot(participants: ["Ana", "Ben"], speaking: "Ben", ownName: nil))
        }
        XCTAssertEqual(CallNaming.names(lines: lines, readings: readings)["1"], "Ben",
                       "Expected Ben to name the voice when the user's name is not known")
        XCTAssertNil(CallNaming.names(lines: lines, readings: readings, myName: "  ben ")["1"],
                     "Expected a voice never to be named with the user's own name, ignoring case and spaces")
        XCTAssertEqual(CallNaming.names(lines: lines, readings: readings, myName: "  ")["1"], "Ben",
                       "Expected a blank user name to exclude nothing")
    }

    /// Voice 1 talks 0-5 s and 10-15 s while Ana is highlighted; voice 2 talks 5.5-9.5 s and 16-20 s while Ben is highlighted. The window marks no row as the user.
    private func meeting(myName: String?, inviteMe: String?) async throws -> (AppModel, String) {
        let reader = OwnNameWindowReader()
        let speech = FakeSpeechTranscriber()
        let launcher = FakeRecorderLauncher()
        let calendar = FakeCalendar()
        var event = DingEvent.test("now", startingIn: -60)
        if let inviteMe { event.invitees = InviteeList(me: Invitee(name: inviteMe, email: nil)) }
        calendar.stubEvents = [event]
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
                             callWindow: reader, myName: myName)
        model.presentMeetings = {}
        model.startsControlServer = false
        model.reload()
        model.startRecording()
        await wait("two speech sessions") { speech.sessions.count == 2 }
        launcher.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let files = try XCTUnwrap(model.recorder.files, "Expected a run folder")
        for url in [files.me, files.them] { try Data("x".utf8).write(to: url) }
        for (at, who) in [(1000, "Ana"), (2000, "Ana"), (12_000, "Ana"), (6000, "Ben"), (7000, "Ben"), (17_000, "Ben")] {
            reader.snapshot = CallWindowSnapshot(participants: ["Ana", "Ben"], speaking: who, ownName: nil)
            model.readCallWindow(atMs: at)
        }
        speech.sessions[1].say(spans.map { TranscriptLine(startMs: $0.1, endMs: $0.2, track: .them, text: "t\($0.1)") })
        model.stopRecording()
        launcher.exit(0)
        await wait("the voice work to finish") { voices.endedCount == 1 }
        let id = try XCTUnwrap(meetings.records.first?.id, "Expected a saved meeting")
        await wait("two numbered voices") { model.speakers(meetingID: id).filter { !$0.isMe }.count == 2 }
        await wait("Ana to name the first voice") { model.speakers(meetingID: id).filter { !$0.isMe }.first?.label == "Ana" }
        return (model, id)
    }

    private func themLabels(_ model: AppModel, _ id: String) -> [String] {
        model.speakers(meetingID: id).filter { !$0.isMe }.map(\.label)
    }

    func testTheUsersMacNameIsNotGivenToAnotherVoice() async throws {
        let (model, id) = try await meeting(myName: "Ben", inviteMe: nil)
        XCTAssertEqual(themLabels(model, id), ["Ana", "Speaker 2"],
                       "Expected the voice highlighted as Ben to stay unnamed because Ben is the user, got \(themLabels(model, id))")
    }

    func testTheInvitedUsersNameIsNotGivenToAnotherVoice() async throws {
        let (model, id) = try await meeting(myName: nil, inviteMe: "BEN")
        XCTAssertEqual(themLabels(model, id), ["Ana", "Speaker 2"],
                       "Expected the voice highlighted as the invited user to stay unnamed, got \(themLabels(model, id))")
    }
}
