import AppKit
import Observation
import KeyboardShortcuts
import DingCore

/// Everything the UI shows, plus the glue between the calendar, timers and alerts.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel.makeShared(underTests: LaunchEnvironment.isUnderTests)

    /// Under tests the model is built from stand-ins, so the host never touches the system.
    @MainActor static func makeShared(underTests: Bool, makeReal: @MainActor () -> AppModel = { AppModel() }) -> AppModel {
        if underTests { return AppModel(calendar: InertCalendar(), notifier: InertNotifier()) }
        return makeReal()
    }

    /// Fetched once for this many days so the next meeting can sit beyond the dropdown range.
    private static let fetchDays = 14
    /// A safety net in case a calendar change notification is missed.
    private static let refreshInterval: TimeInterval = 15 * 60
    /// How often a meeting's start and end are checked for automatic transcribing.
    private static let followInterval: TimeInterval = 30
    /// Preference writes (sliders, the hotkey recorder) arrive in bursts.
    private static let preferenceDebounce: Duration = .milliseconds(250)

    var now = Date()
    var events: [DingEvent] = []
    var accounts: [CalendarAccount] = []
    var access: CalendarAccess = .notDetermined
    var isMenuPresented = false
    /// Bumped when any preference changes, so views reading derived state refresh.
    var prefsVersion = 0

    @ObservationIgnored let calendar: CalendarSource
    @ObservationIgnored private let scheduler: Scheduler
    @ObservationIgnored private var started = false
    @ObservationIgnored private var preferencesTask: Task<Void, Never>?
    @ObservationIgnored private var controlListener: ControlListener?
    /// Off in tests: the socket is shared with the running app, so a test must never take it over.
    @ObservationIgnored var startsControlServer = true

    // Side effects, replaceable so tests never open browsers, windows or alerts.
    @ObservationIgnored var openLink: (MeetingLink) -> Void = { LinkOpener.open($0) }
    @ObservationIgnored var presentAlert: (DingEvent, AlertMode) -> Void
    @ObservationIgnored var presentSettings: () -> Void = { SettingsWindowController.shared.show() }

    let recorder: MeetingRecorder
    let meetings: MeetingsModel
    let voices: MeetingVoices
    let voiceMemory: VoiceMemoryService
    let checkNotifier: CheckNotifier
    /// Reads the Zoom or Teams call window; nil in the App Store build and, unless one is passed in, under tests.
    let callWindow: CallWindowReading?
    /// How often the call window is read while transcribing.
    static let callReadInterval: TimeInterval = 3
    /// The user's name on this Mac; never given to another voice.
    private let myName: String?
    /// What the call window showed, per recording id.
    @ObservationIgnored private var callReadings: [String: [CallReading]] = [:]
    @ObservationIgnored private var callTimer: Task<Void, Never>?
    /// The stored meetings with their speakers, for assistants the user has allowed to read them.
    @ObservationIgnored private(set) var recordedMeetings: () -> [RecordedMeeting] = { [] }
    /// The meeting whose "Check who spoke" sheet is open.
    var checkSheetMeetingID: String?
    /// The meeting the Meetings window is asking to delete.
    private(set) var deleteConfirmationMeetingID: String?
    @ObservationIgnored var presentMeetings: () -> Void = {}
    /// Asks whether to transcribe a meeting that has begun; the answer comes back through the closure.
    @ObservationIgnored var askToTranscribe: (DingEvent, @escaping @MainActor (Bool) -> Void) -> Void = { event, answer in
        if LaunchEnvironment.isUnderTests { return }
        TranscribePrompt.ask(event, answer: answer)
    }
    /// Meetings already started or asked about, so each is handled once.
    @ObservationIgnored private var followedMeetingIDs: Set<String> = []
    /// The meeting Ding started by itself, which it stops when it ends. Its end is read from `events` by id, so a moved end counts; the copy is the fallback if the event is gone.
    @ObservationIgnored private var autoStarted: (id: String, end: Date)?
    /// Set when the real voice work is built: they follow the recording being made.
    @ObservationIgnored private var voiceStore: MeetingVoiceStore?
    @ObservationIgnored private var themAudio: FileThemAudio?
    @ObservationIgnored private var voiceChain: Task<Void, Never>?
    @ObservationIgnored private var voiceJobs = 0
    /// The recording's transcript is saved at most this often while it grows.
    private static let saveInterval: TimeInterval = 1
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    // What stops transcribing besides the calendar end and a stop by hand.
    private static let callReleaseWait: TimeInterval = 30
    private static let quietLimit: TimeInterval = 10 * 60
    @ObservationIgnored private let microphone: MicrophoneUseSource
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var sleepToken: NSObjectProtocol?
    /// A call app has used the microphone during this transcription.
    @ObservationIgnored private var callSeen = false
    /// Call apps on the microphone now.
    @ObservationIgnored private var callApps: Set<String> = []
    /// On the model's clock: when the last call app let go.
    @ObservationIgnored private var callReleasedAt: Date?
    /// On the model's clock: when this transcription started and when speech last arrived.
    @ObservationIgnored private var transcribingSince = Date()
    @ObservationIgnored private var lastSpeech = Date()

    init(calendar: CalendarSource? = nil, notifier: NotificationScheduling? = nil, recorder: MeetingRecorder? = nil,
         meetings: MeetingsModel? = nil, speech: SpeechTranscribing? = nil, voices: MeetingVoices? = nil,
         checkNotifier: CheckNotifier? = nil, voiceMemory: VoiceMemoryService? = nil,
         recordedMeetings: (() -> [RecordedMeeting])? = nil,
         microphone: MicrophoneUseSource? = nil, clock: @escaping () -> Date = Date.init,
         sleepNotifications: NotificationCenter? = nil, callWindow: CallWindowReading? = nil, myName: String? = nil) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let appleSilicon = true
        #else
        let appleSilicon = false
        #endif
        let inert = LaunchEnvironment.isUnderTests
        self.recorder = recorder ?? MeetingRecorder(
            launcher: inert ? InertRecorderLauncher() : HelperLauncher(),
            root: inert ? nil : MeetingRecorder.defaultRoot(),
            availability: RecorderAvailability.check(osVersion: version, isAppleSilicon: appleSilicon),
            speech: speech ?? (inert ? nil : AppleSpeechTranscriber()))
        self.meetings = meetings ?? MeetingsModel(store: MeetingStore(root: inert ? nil : MeetingRecorder.defaultRoot()))
        if let voices {
            self.voices = voices
            // A store or audio over this model's meetings still follows the meeting the voice work is on.
            self.voiceStore = voices.store as? MeetingVoiceStore
            self.themAudio = voices.audio as? FileThemAudio
        } else {
            // MeetingVoices asks for the embedder on first use and only while the setting is on; the model loads on its first print.
            let store = MeetingVoiceStore(meetings: self.meetings)
            let audio = FileThemAudio()
            self.voiceStore = store
            self.themAudio = audio
            self.voices = MeetingVoices(embedder: { SherpaVoiceEmbedder() }, audio: audio,
                                        isEnabled: { Pref.defaults.bool(forKey: Pref.tellVoicesApart) }, store: store)
        }
        // Under tests the real one keeps its file in a temporary folder, never the app's container.
        let voiceStore: FileVoiceStore
        if LaunchEnvironment.isUnderTests {
            voiceStore = FileVoiceStore(root: FileManager.default.temporaryDirectory
                .appendingPathComponent("DingVoices-\(UUID().uuidString)", isDirectory: true))
        } else if AppInfo.isDownloadBuild, let bundleID = Bundle.main.bundleIdentifier {
            voiceStore = .download(home: FileManager.default.homeDirectoryForCurrentUser, bundleID: bundleID)
        } else {
            voiceStore = FileVoiceStore(root: FileVoiceStore.defaultRoot())
        }
        self.voiceMemory = voiceMemory ?? VoiceMemoryService(store: voiceStore, access: self.meetings, preferences: Preferences())
        self.myName = myName ?? (LaunchEnvironment.isUnderTests ? nil : NSFullUserName())
        if let callWindow {
            self.callWindow = callWindow
        } else {
            #if DING_DIRECT
            self.callWindow = inert ? nil : AccessibilityCallWindow()
            #else
            self.callWindow = nil
            #endif
        }
        self.checkNotifier = checkNotifier ?? CheckNotifier(
            notifier: LaunchEnvironment.isUnderTests ? InertCheckNotifier() : UserCheckNotifier(),
            setting: { Pref.checkWhoSpokeSetting })
        self.microphone = microphone ?? (inert ? InertMicrophoneUse() : CoreAudioMicrophoneUse())
        self.clock = clock
        self.calendar = calendar ?? CalendarStore()
        self.scheduler = Scheduler(notifier: notifier ?? UserNotificationScheduler())
        let alerts = AlertController()
        self.presentAlert = { alerts.show($0, mode: $1) }
        self.recorder.onFinished = { [weak self] in self?.recordingFinished($0) }
        self.recorder.onThemLines = { [weak self] in self?.themLinesFinal($0) }
        self.recorder.afterFinished = { [weak self] record in
            guard let self else { return }
            await endVoiceWork(of: record)
        }
        // A transcript still growing at launch was cut off by a crash or force-quit: it is over.
        for var record in self.meetings.records where !record.isFinal {
            record.isFinal = true
            self.meetings.upsert(record)
        }
        self.meetings.rememberedMatches = { [weak self] lines in self?.rememberedMatches(in: lines) ?? [:] }
        self.voiceMemory.housekeeping()
        self.recordedMeetings = recordedMeetings ?? { [weak self] in
            guard let self else { return [] }
            return self.meetings.records.map { RecordedMeeting(record: $0, speakers: self.speakers(meetingID: $0.id)) }
        }
        self.microphone.onChange = { [weak self] in self?.microphoneChanged() }
        self.recorder.onLines = { [weak self] _ in self?.lastSpeech = self?.clock() ?? Date() }
        let sleepCenter = sleepNotifications ?? (inert ? NotificationCenter() : NSWorkspace.shared.notificationCenter)
        sleepToken = sleepCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopTranscribing(.macAsleep) }
        }
        watchRecording()
        watchPhase()
    }

    deinit {
        if let sleepToken { NSWorkspace.shared.notificationCenter.removeObserver(sleepToken) }
    }

    // MARK: Call apps

    /// Whether a bundle ID is a call app: not Ding itself, not a dictation app; a browser's helper is the browser.
    private func callApp(_ id: String) -> String? {
        if let own = Bundle.main.bundleIdentifier, id == own || id.hasPrefix(own + ".") { return nil }
        let app = id.range(of: ".helper", options: .caseInsensitive).map { String(id[..<$0.lowerBound]) } ?? id
        if app.isEmpty || MicrophoneUse.dictationBundleIDs.contains(app) || MicrophoneUse.dictationBundleIDs.contains(id) { return nil }
        return app
    }

    private var isTranscribing: Bool {
        recorder.phase == .starting || isRecordingPhase
    }

    private func beginTranscribing() {
        let start = clock()
        transcribingSince = start
        lastSpeech = start
        callSeen = false
        callApps = []
        callReleasedAt = nil
        readMicrophone()
    }

    /// Reads who is on the microphone; a call app seen turns off the 3-minute silence stop, and the last one letting go starts the 30 seconds.
    private func readMicrophone() {
        guard isTranscribing else { return }
        callApps = Set(microphone.bundleIDsUsingMicrophone.compactMap(callApp))
        if !callApps.isEmpty {
            callSeen = true
            callReleasedAt = nil
            recorder.disableSilenceStop()
        } else if callSeen, callReleasedAt == nil {
            callReleasedAt = clock()
        }
    }

    private func microphoneChanged() { readMicrophone() }

    private func stopTranscribing(_ reason: TranscriptStopReason) {
        guard isTranscribing else { return }
        autoStarted = nil
        if let id = recorder.event?.id { followedMeetingIDs.insert(id) }
        recorder.stop(reason: reason)
    }

    /// The stops judged on the model's clock.
    private func checkCallAndQuiet() {
        guard isTranscribing, autoStarted != nil else { return }
        readMicrophone()
        let current = clock()
        if current.timeIntervalSince(max(transcribingSince, lastSpeech)) >= Self.quietLimit {
            stopTranscribing(.quiet)
        } else if callSeen, callApps.isEmpty, let released = callReleasedAt,
                  current.timeIntervalSince(released) >= Self.callReleaseWait {
            stopTranscribing(.callEnded)
        }
    }

    // MARK: Transcript saving

    private func watchRecording() {
        withObservationTracking { _ = recorder.current } onChange: { [weak self] in
            Task { @MainActor in
                self?.recordingChanged()
                self?.watchRecording()
            }
        }
    }

    /// Reads the call window every `callReadInterval` while a transcription is starting or recording.
    private func watchPhase() {
        withObservationTracking { _ = recorder.phase } onChange: { [weak self] in
            Task { @MainActor in
                self?.phaseChanged()
                self?.watchPhase()
            }
        }
    }

    private func phaseChanged() {
        let active: Bool
        switch recorder.phase {
        case .starting, .recording: active = true
        default: active = false
        }
        guard active, callWindow != nil else {
            if !active { callTimer?.cancel(); callTimer = nil }
            return
        }
        guard callTimer == nil else { return }
        callTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.callReadInterval))
                guard !Task.isCancelled, let self else { return }
                await readCallWindowOffMain()
            }
        }
    }

    /// What a reading needs: the recording, its Zoom or Teams service, and the time since it started.
    private func callReadingContext() -> (reader: CallWindowReading, id: String, service: MeetingService, elapsed: Int)? {
        guard let callWindow, callWindow.isTrusted, let id = recorder.current?.id,
              let service = recorder.event?.link?.service, service == .zoom || service == .teams else { return nil }
        switch recorder.phase {
        case .starting: return (callWindow, id, service, 0)
        case .recording(let since): return (callWindow, id, service, max(0, Int(Date().timeIntervalSince(since) * 1000)))
        default: return nil
        }
    }

    private func storeCallReading(_ window: CallWindowSnapshot?, id: String, atMs: Int) {
        guard let window else { return }
        callReadings[id, default: []].append(CallReading(atMs: atMs, window: window))
        if var record = meetings.records.first(where: { $0.id == id }) {
            record.callReadings = callReadings[id]
            meetings.upsert(record, persist: false)
        }
    }

    /// Takes one reading of the call window for the recording's timeline, at `atMs` or the time since it started. Does
    /// nothing without a reader that is trusted, a Zoom or Teams meeting being transcribed, and a window to read.
    func readCallWindow(atMs: Int? = nil) {
        guard let context = callReadingContext() else { return }
        storeCallReading(context.reader.read(service: context.service), id: context.id, atMs: atMs ?? context.elapsed)
    }

    /// The timed reading: the walk runs off the main actor and a result arriving after the recording stopped is dropped.
    func readCallWindowOffMain() async {
        guard let context = callReadingContext() else { return }
        let scan = context.reader.scan(service: context.service)
        let window = await Task.detached { scan() }.value
        guard recorder.current?.id == context.id else { return }
        switch recorder.phase {
        case .starting, .recording: storeCallReading(window, id: context.id, atMs: context.elapsed)
        default: return
        }
    }

    /// Names each other voice after the participant highlighted while it spoke, when one leads clearly; a name set by hand stays.
    private func nameFromCallWindow(meetingID: String) {
        guard let record = meetings.records.first(where: { $0.id == meetingID }),
              let readings = record.callReadings, !readings.isEmpty else { return }
        let mine = myName?.trimmingCharacters(in: .whitespaces).lowercased()
        let names = CallNaming.names(lines: record.lines, readings: readings, myName: record.myName)
            .filter { $0.value.trimmingCharacters(in: .whitespaces).lowercased() != mine }
        guard !names.isEmpty else { return }
        var changed = false
        let named = speakers(meetingID: meetingID).map { speaker -> MeetingSpeaker in
            guard let name = names[speaker.id], !speaker.isMe, !speaker.isUserSet else { return speaker }
            changed = true
            var speaker = speaker
            speaker.name = name
            speaker.isGuess = false
            return speaker
        }
        if changed { meetings.saveSpeakers(meetingID: meetingID, speakers: named, lines: record.lines) }
    }

    /// Saves the growing transcript, at most once per `saveInterval`; the last change waits its turn.
    private func recordingChanged() {
        guard let record = recorder.current, !record.isFinal else { return }
        meetings.upsert(record, persist: false)
        let wait = Self.saveInterval - Date().timeIntervalSince(lastSave)
        if wait <= 0 {
            saveTask?.cancel()
            saveTask = nil
            lastSave = Date()
            meetings.upsert(record)
        } else if saveTask == nil {
            saveTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                saveTask = nil
                lastSave = Date()
                if let latest = recorder.current, !latest.isFinal { meetings.upsert(latest) }
            }
        }
    }

    /// The voice work reads the recording with this id.
    private func followRecording(_ id: String, files: MeetingFiles?) {
        voiceStore?.meetingID = id
        themAudio?.use(files)
    }

    /// Ended meetings get their voice work one at a time, each on its own meeting's lines and audio; while one is
    /// waiting or running, live lines of a newer recording are left to that recording's own end.
    private func endVoiceWork(of record: MeetingRecord) async {
        // The folder is named after the meeting, beside the folder of whichever recording is current.
        let files = recorder.files.map { MeetingFiles(directory: $0.directory.deletingLastPathComponent()
            .appendingPathComponent(record.id, isDirectory: true)) }
        voiceJobs += 1
        let previous = voiceChain
        let job = Task { @MainActor in
            await previous?.value
            followRecording(record.id, files: files)
            voices.statusMeetingID = record.id
            await voices.meetingEnded()
            nameFromCallWindow(meetingID: record.id)
            voiceMemory.meetingEnded(id: record.id)
        }
        voiceChain = job
        await job.value
        voiceJobs -= 1
    }

    /// The meeting's labels are final: asks the notifier whether to send "Check who spoke".
    private func checkNotifyFinished(_ id: String) {
        guard let record = meetings.records.first(where: { $0.id == id }) else { return }
        checkNotifier.meetingFinished(meetingID: id, meetingTitle: TranscriptFormat.listTitle(record),
                                      speakers: speakers(meetingID: id))
    }

    private func themLinesFinal(_ lines: [TranscriptLine]) {
        guard voiceJobs == 0 else { return }
        if let id = recorder.current?.id { followRecording(id, files: recorder.files) }
        for line in lines { voices.lineFinalized(VoiceLine(id: line.id, startMs: line.startMs, endMs: line.endMs)) }
    }

    private func recordingFinished(_ record: MeetingRecord) {
        // The pending save, if any, is for the newest recording: an earlier one finishing late must not drop it.
        if record.id == recorder.current?.id {
            saveTask?.cancel()
            saveTask = nil
        }
        var record = record
        if let readings = callReadings[record.id] { record.callReadings = readings }
        meetings.upsert(record)
        checkNotifyFinished(record.id)
    }

    // MARK: Derived state

    var visibleEvents: [DingEvent] {
        _ = prefsVersion
        return Pref.eventFilter.apply(events)
    }

    var groups: [DayGroup] {
        DayGrouping.group(visibleEvents, now: now, days: Pref.days)
    }

    var nextEvent: DingEvent? {
        NextEvent.select(from: visibleEvents, now: now)
    }

    var recordingTarget: DingEvent? {
        RecordingTarget.pick(events: events, now: now)
    }

    var menuBarText: String? {
        _ = prefsVersion
        return MenuBarText.make(next: nextEvent, now: now, options: Pref.menuBarOptions)
    }

    // MARK: Lifecycle

    func start(requestNotificationPermission: Bool = true) {
        guard !started else { return }
        started = true
        Pref.registerDefaults()

        calendar.onChange = { [weak self] in self?.reload() }
        scheduler.onTick = { [weak self] in self?.tick() }
        scheduler.onAlert = { [weak self] event in
            self?.presentAlert(event, Pref.alertSettings.mode)
        }
        if requestNotificationPermission { scheduler.requestNotificationPermission() }

        observeSystem()
        registerHotkeys()
        if startsControlServer { startControlServer() }

        Task {
            if calendar.access == .notDetermined { await calendar.requestAccess() }
            reload()
        }
    }

    /// The control service exactly as the app starts it, fed only the events the user chose to see.
    func makeControlService() -> ControlService {
        ControlService(environment: .init(
            events: { [weak self] in self?.visibleEvents ?? [] },
            access: { [weak self] in self?.access ?? .notDetermined },
            permissions: { Pref.controlPermissions },
            join: { [weak self] in self?.join($0) },
            recordings: { [weak self] in self?.recordedMeetings() ?? [] }
        ))
    }

    private func startControlServer() {
        controlListener = ControlListener(service: makeControlService())
        controlListener?.start()
    }

    func stopControlServer() {
        controlListener?.stop()
    }

    private func registerHotkeys() {
        KeyboardShortcuts.onKeyUp(for: .openMenu) { [weak self] in
            Task { @MainActor in self?.isMenuPresented.toggle() }
        }
        KeyboardShortcuts.onKeyUp(for: .joinNext) { [weak self] in
            Task { @MainActor in self?.joinNext() }
        }
    }

    private func observeSystem() {
        let center = NotificationCenter.default
        center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferencesChanged() }
        }

        // Wake, clock jumps, time zone changes and midnight all invalidate timers and day grouping. Becoming
        // active covers a calendar or account added in System Settings whose change notification was missed.
        let reloadTriggers: [(NotificationCenter, Notification.Name)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
            (center, .NSSystemClockDidChange),
            (center, .NSSystemTimeZoneDidChange),
            (center, .NSCalendarDayChanged),
            (center, NSApplication.didBecomeActiveNotification),
        ]
        for (source, name) in reloadTriggers {
            source.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }

        Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        Timer.scheduledTimer(withTimeInterval: Self.followInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followMeetings() }
        }
    }

    // MARK: Updates

    func reload() {
        access = calendar.access
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: Self.fetchDays, to: start)
            ?? start.addingTimeInterval(Double(Self.fetchDays) * 24 * 3600)
        events = calendar.events(from: start, to: end)
        accounts = calendar.accounts()
        now = Date()
        rebuildSchedule()
        followMeetings(now: now)
    }

    /// Starts, asks about or stops transcribing as the meeting on now begins and ends, per the automatic setting.
    func followMeetings(now: Date = Date()) {
        checkCallAndQuiet()
        if let auto = autoStarted, now >= (events.first(where: { $0.id == auto.id })?.end ?? auto.end) {
            if callSeen {
                // A call app was seen: only the call ending, quiet or sleep stop it, not the calendar end.
            } else if recorder.event?.id == auto.id, isTranscribing {
                stopTranscribing(.calendarEnd)
            } else {
                autoStarted = nil
            }
        }
        let setting = Pref.autoTranscribeSetting
        guard setting != .never, recorder.availability == .available else { return }
        switch recorder.phase {
        case .idle, .failed: break
        default:
            if let id = recorder.event?.id { followedMeetingIDs.insert(id) }
            return
        }
        guard let event = RecordingTarget.pick(events: events, now: now),
              event.start <= now, now < event.end, !followedMeetingIDs.contains(event.id) else { return }
        followedMeetingIDs.insert(event.id)
        switch setting {
        case .always: startAutomatically(event)
        case .askEachTime:
            askToTranscribe(event) { [weak self] yes in
                guard yes else { return }
                self?.startAutomatically(event)
            }
        case .never: break
        }
    }

    private var isRecordingPhase: Bool {
        if case .recording = recorder.phase { return true }
        return false
    }

    private func startAutomatically(_ event: DingEvent) {
        switch recorder.phase {
        case .idle, .failed: break
        default: return
        }
        recorder.start(event: event, stopsWhenCallEnds: true)
        autoStarted = (event.id, event.end)
        beginTranscribing()
    }

    func requestCalendarAccess() {
        Task { await calendar.requestAccess() }
    }

    private func tick() {
        now = Date()
        scheduler.scheduleTick(next: nextEvent)
        followMeetings(now: now)
    }

    private func rebuildSchedule() {
        scheduler.update(events: visibleEvents, next: nextEvent, settings: Pref.alertSettings)
    }

    private func preferencesChanged() {
        preferencesTask?.cancel()
        preferencesTask = Task { [weak self] in
            try? await Task.sleep(for: Self.preferenceDebounce)
            guard !Task.isCancelled, let self else { return }
            prefsVersion += 1
            now = Date()
            rebuildSchedule()
            followMeetings(now: now)
        }
    }

    // MARK: Actions

    func join(_ event: DingEvent) {
        guard let link = event.link else { return }
        isMenuPresented = false
        openLink(link)
    }

    func joinNext() {
        guard let event = JoinSelection.candidate(from: visibleEvents, now: Date()) else { return }
        join(event)
    }

    /// Shows the configured alert for a made-up meeting, so it can be seen without waiting for one. The
    /// meeting starts when the alert would really appear relative to it, so the countdown looks right.
    func previewAlert() {
        let settings = Pref.alertSettings
        let start = Date().addingTimeInterval(Double(max(settings.alertLeadMinutes, 0)) * 60)
        let sample = DingEvent(
            id: "preview", title: "Preview: Team standup", start: start, end: start.addingTimeInterval(30 * 60),
            link: MeetingLink(service: .zoom, url: URL(string: "https://zoom.us/")!)
        )
        presentAlert(sample, settings.mode)
    }

    func startRecording() {
        guard let event = recordingTarget else { return }
        followedMeetingIDs.insert(event.id)
        if !isTranscribing { autoStarted = nil }
        recorder.start(event: event)
        beginTranscribing()
    }

    func stopRecording() {
        if let id = recorder.event?.id { followedMeetingIDs.insert(id) }
        recorder.stop()
    }

    // MARK: Who spoke

    func openCheck(meetingID: String) {
        checkSheetMeetingID = meetingID
        meetings.selectedID = meetingID
        presentMeetings()
    }

    /// A meeting can be deleted once its recorder run has completed: not while it records or its transcript is finishing.
    func canDelete(meetingID: String) -> Bool {
        guard meetings.records.contains(where: { $0.id == meetingID }) else { return false }
        return !recorder.unfinishedIDs.contains(meetingID)
    }

    func requestDelete(meetingID: String) {
        guard canDelete(meetingID: meetingID) else { return }
        deleteConfirmationMeetingID = meetingID
    }

    func cancelDelete() {
        deleteConfirmationMeetingID = nil
    }

    func confirmDelete() {
        guard let id = deleteConfirmationMeetingID else { return }
        meetings.delete(meetingID: id)
        deleteConfirmationMeetingID = nil
    }

    func closeCheck() {
        checkSheetMeetingID = nil
    }

    /// The selected meeting's transcript as the Meetings window shows it, one "0:12 Sam: text" line per line; nil
    /// when nothing is selected or the meeting has no lines.
    var selectedTranscriptText: String? {
        guard let id = meetings.selectedID, let record = meetings.records.first(where: { $0.id == id }),
              !record.lines.isEmpty else { return nil }
        let shown = meetings.content().transcriptLines
        let speakers = speakers(meetingID: id)
        let rows = zip(record.lines, shown).map { line, drawn -> String in
            let name: String
            if line.track == .me {
                name = drawn.speaker.text
            } else {
                name = (speakers.first { $0.id == line.speakerID }
                    ?? .voice(id: line.speakerID, number: Int(line.speakerID) ?? 1)).label
            }
            return "\(drawn.clock) \(name): \(drawn.text)"
        }
        return rows.joined(separator: "\n")
    }

    /// Puts the selected transcript on the clipboard; does nothing when there is none.
    func copyTranscript(copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }) {
        if let text = selectedTranscriptText { copy(text) }
    }

    /// The meeting's stored speakers, or those the naming rules give its lines and invitees.
    func speakers(meetingID: String) -> [MeetingSpeaker] {
        guard let record = meetings.records.first(where: { $0.id == meetingID }) else { return [] }
        if let stored = record.speakers { return stored }
        let revision = voiceMemory.revision
        if let c = derivedSpeakers[meetingID], c.lines == record.lines, c.invitees == record.invitees,
           c.revision == revision { return c.speakers }
        let derived = MeetingSpeaker.derive(lines: record.lines, invitees: record.invitees,
                                            remembered: rememberedMatches(in: record.lines))
        derivedSpeakers[meetingID] = (record.lines, record.invitees, revision, derived)
        return derived
    }

    /// The remembered named voice each voice number of the lines resembles most.
    private func rememberedMatches(in lines: [TranscriptLine]) -> [Int: RememberedMatch] {
        var prints: [Int: [VoicePrint]] = [:]
        for line in lines where line.track == .them {
            if let number = line.speakerNumber { prints[number, default: []] += line.prints ?? [] }
        }
        var result: [Int: RememberedMatch] = [:]
        for (number, list) in prints {
            guard let print = VoicePrint.average(list.map { ($0, 1) }),
                  let match = voiceMemory.library.bestMatch(for: print, among: .named),
                  let name = match.voice.name else { continue }
            result[number] = RememberedMatch(name: name, similarity: match.similarity)
        }
        return result
    }

    /// The last derived speakers per meeting, so redrawing a long transcript derives them once.
    @ObservationIgnored private var derivedSpeakers: [String: (lines: [TranscriptLine], invitees: [Invitee], revision: Int, speakers: [MeetingSpeaker])] = [:]

    func confirmSpeaker(_ speakerID: String, meetingID: String) {
        let current = speakers(meetingID: meetingID)
        guard let name = current.first(where: { $0.id == speakerID })?.name else { return }
        remember(speakerID, as: name, meetingID: meetingID, among: current)
        apply(SpeakerEdits.confirm(speakerID, in: current), from: speakerID, name: name, meetingID: meetingID)
    }

    func nameSpeaker(_ speakerID: String, as name: String, meetingID: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        remember(speakerID, as: name, meetingID: meetingID, among: speakers(meetingID: meetingID))
        apply(SpeakerEdits.name(speakerID, as: name, in: speakers(meetingID: meetingID)),
              from: speakerID, name: name, meetingID: meetingID)
    }

    /// A name the user set or confirmed goes to the voice memory; "You" never does.
    private func remember(_ speakerID: String, as name: String, meetingID: String, among speakers: [MeetingSpeaker]) {
        guard !name.isEmpty, let speaker = speakers.first(where: { $0.id == speakerID }), !speaker.isMe else { return }
        voiceMemory.userNamedVoice(meetingID: meetingID, voiceID: speakerID, name: name)
    }

    func mergeSpeaker(_ speakerID: String, into other: String, meetingID: String) {
        guard let record = meetings.records.first(where: { $0.id == meetingID }) else { return }
        let result = SpeakerEdits.merge(speakerID, into: other, lines: record.lines, speakers: speakers(meetingID: meetingID))
        meetings.saveSpeakers(meetingID: meetingID, speakers: result.speakers, lines: result.lines)
    }

    func splitSpeaker(_ speakerID: String, atLine lineIndex: Int, meetingID: String) {
        guard let record = meetings.records.first(where: { $0.id == meetingID }) else { return }
        let result = SpeakerEdits.split(speakerID, atLine: lineIndex, lines: record.lines, speakers: speakers(meetingID: meetingID))
        meetings.saveSpeakers(meetingID: meetingID, speakers: result.speakers, lines: result.lines)
    }

    private func apply(_ edited: [MeetingSpeaker], from speakerID: String, name: String, meetingID: String) {
        meetings.applySpeakerEdit(edited, from: speakerID, name: name, meetingID: meetingID)
    }

    func openSettings() {
        isMenuPresented = false
        reload()  // so the calendar list is current even if a change was missed
        presentSettings()
    }
}
