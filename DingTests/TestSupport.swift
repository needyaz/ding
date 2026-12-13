import XCTest
import DingCore

/// The app these tests belong to. The tests run unhosted under `xcrun xctest`, so `Bundle.main` is the xctest tool; the
/// built app (Ding Dev.app) sits beside the test bundle, which is where the embedded helpers and resources are looked up.
enum BuiltApp {
    static var url: URL? {
        if let path = ProcessInfo.processInfo.environment["DING_APP_PATH"] { return URL(fileURLWithPath: path) }
        let products = Bundle(for: IsolatedDefaultsTestCase.self).bundleURL.deletingLastPathComponent()
        let apps = (try? FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: nil)) ?? []
        return apps.first { $0.pathExtension == "app" }
    }

    static var bundle: Bundle? { url.flatMap { Bundle(url: $0) } }
}

/// Runs against an isolated defaults suite so tests never touch the user's real settings.
@MainActor
class IsolatedDefaultsTestCase: XCTestCase {
    private(set) var suite: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "blue.luci.DingTests.\(UUID().uuidString)"
        suite = UserDefaults(suiteName: suiteName)
        Pref.defaults = suite
        Pref.registerDefaults()
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        Pref.defaults = .standard
        super.tearDown()
    }
}

extension AppModel {
    /// A model wired to fakes: no EventKit, no notification center.
    static func test(calendar: CalendarSource? = nil, notifier: NotificationScheduling? = nil, recorder: MeetingRecorder? = nil,
                     speech: SpeechTranscribing? = nil, meetings: MeetingsModel? = nil, voices: MeetingVoices? = nil,
                     checkNotifier: CheckNotifier? = nil, voiceMemory: VoiceMemoryService? = nil,
                     recordedMeetings: (() -> [RecordedMeeting])? = nil,
                     callWindow: CallWindowReading? = nil) -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DingTests-\(UUID().uuidString)", isDirectory: true)
        let speech = speech ?? FakeSpeechTranscriber()
        let recorder = recorder ?? MeetingRecorder(launcher: FakeRecorderLauncher(), root: root, speech: speech)
        let meetings = meetings ?? MeetingsModel(store: MeetingStore(root: root))
        let model = AppModel(calendar: calendar ?? FakeCalendar(), notifier: notifier ?? FakeNotifier(), recorder: recorder,
                             meetings: meetings, speech: speech,
                             voices: voices ?? MeetingVoices(embedder: { FakeVoiceEmbedder() }, audio: FakeThemAudio(),
                                                             isEnabled: { Pref.defaults.bool(forKey: Pref.tellVoicesApart) },
                                                             store: FakeVoiceStore()),
                             checkNotifier: checkNotifier ?? CheckNotifier(notifier: FakeCheckNotifier(),
                                                                           setting: { Pref.checkWhoSpokeSetting }),
                             voiceMemory: voiceMemory ?? VoiceMemoryService(store: InMemoryVoiceStore(), access: FakeMeetingVoiceAccess(),
                                                                            preferences: Preferences()),
                             recordedMeetings: recordedMeetings,  // nil: the real closure, over this model's own meetings
                             callWindow: callWindow)
        model.presentMeetings = {}
        model.startsControlServer = false  // the socket belongs to the real app
        return model
    }
}

extension DingEvent {
    /// A 30-minute event starting `seconds` from `now`. `link: true` gives it a Zoom link.
    static func test(
        _ id: String, startingIn seconds: TimeInterval, from now: Date = Date(), minutes: Int = 30,
        link: Bool = true, allDay: Bool = false, response: ResponseStatus = .accepted, calendarID: String = "cal"
    ) -> DingEvent {
        let start = now.addingTimeInterval(seconds)
        return DingEvent(
            id: id, title: "Event \(id)", start: start, end: start.addingTimeInterval(Double(minutes) * 60), isAllDay: allDay,
            calendarID: calendarID, response: response,
            link: link ? MeetingLink(service: .zoom, url: URL(string: "https://zoom.us/j/1")!) : nil
        )
    }
}
