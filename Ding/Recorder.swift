import Foundation
import Observation
import DingCore
import DingIPC

protocol RecorderProcess: AnyObject {
    /// Writes the command and a newline to the helper's standard input.
    func send(_ command: String)
    func terminate()
}

protocol RecorderLaunching: AnyObject {
    /// Starts the recorder program with these arguments. `onOutput` gets standard output as it arrives,
    /// `onError` each line of standard error, `onExit` the exit status once.
    func launch(arguments: [String],
                onOutput: @escaping @MainActor (Data) -> Void,
                onError: @escaping @MainActor (String) -> Void,
                onExit: @escaping @MainActor (Int32) -> Void) throws -> RecorderProcess
}

/// Records one meeting at a time through the recorder helper and, with a speech engine, turns what it hears into
/// a transcript. The audio is a working file: it is deleted once the transcript work of its run has ended,
/// whatever ended the recording. Each launch is its own run with its own folder, record and sessions, and what
/// an earlier run reports late only reaches that run's own record and folder.
@MainActor @Observable
final class MeetingRecorder {
    @MainActor private final class Run {
        let files: MeetingFiles
        var process: RecorderProcess?
        var parser = RecorderFrameParser()
        var sawMicRefusal = false
        var callSound = CallSoundWatch()
        /// Ding started this run by itself, so the end of the call stops it.
        var stopsWhenCallEnds = false
        var stopSent = false
        /// Why Ding stopped this run, when it did; nil for a stop by hand.
        var stopReason: TranscriptStopReason?
        var stoppedAt: Date?
        /// No more sound is taken: the recording is over.
        var finished = false
        var record: MeetingRecord?
        var endedAt: Date?
        var sessions: [RecorderTrack: SpeechSession] = [:]
        var opened = false
        var waiting: [PcmChunk] = []
        var preparing: Task<Void, Never>?
        var completed = false
        /// The speech engine has answered, so the sessions (if any) are all there is to wait for.
        var prepared = false
        init(files: MeetingFiles) { self.files = files }
    }

    let launcher: RecorderLaunching
    private(set) var phase: RecorderPhase = .idle
    private(set) var warnings: Set<RecorderWarning> = []
    private(set) var files: MeetingFiles?
    private(set) var event: DingEvent?
    let availability: RecorderAvailability
    let speech: SpeechTranscribing?
    /// The record of the latest run; it stays after the run ends until the next start.
    private(set) var current: MeetingRecord?
    /// Called once per run when its transcript is final (or, when Ding quits, as far as it got).
    @ObservationIgnored var onFinished: (@MainActor (MeetingRecord) -> Void)?
    /// Called for the lines of the other side's track as they become final.
    @ObservationIgnored var onThemLines: (@MainActor ([TranscriptLine]) -> Void)?
    /// Called for the lines of either track as they become final.
    @ObservationIgnored var onLines: (@MainActor ([TranscriptLine]) -> Void)?
    /// Work on the final transcript that reads the audio: the audio is deleted when it returns, whatever the outcome.
    /// Quitting Ding does not wait for it.
    /// Recordings whose audio waits for the voice work, by folder.
    @ObservationIgnored private var awaitingVoiceWork: [String: MeetingFiles] = [:]
    @ObservationIgnored var afterFinished: (@MainActor (MeetingRecord) async -> Void)?

    @ObservationIgnored private let root: URL?
    /// The folder the recorder was given, nil when it has none.
    var meetingsFolder: URL? { root }
    /// The ids of the runs not yet completed: the one recording and earlier ones still finishing their sessions.
    var unfinishedIDs: Set<String> { Set(incomplete.map { $0.files.directory.lastPathComponent }) }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let stopGrace: TimeInterval
    @ObservationIgnored private var run: Run?
    /// Runs not yet completed: an earlier one can still be finishing its sessions while a newer one records.
    @ObservationIgnored private var incomplete: [Run] = []
    @ObservationIgnored private var graceTask: Task<Void, Never>?

    init(launcher: RecorderLaunching, root: URL?, availability: RecorderAvailability = .available,
         now: @escaping () -> Date = Date.init, stopGrace: TimeInterval = 10,
         speech: SpeechTranscribing? = nil) {
        self.launcher = launcher
        self.root = root
        self.availability = availability
        self.now = now
        self.stopGrace = stopGrace
        self.speech = speech
        if let root { Self.deleteLeftoverAudio(root: root) }
    }

    /// Audio left by a crash of Ding: every .m4a under root/Meetings goes, no folder and no other file.
    private static func deleteLeftoverAudio(root: URL) {
        let fm = FileManager.default
        let meetings = root.appendingPathComponent("Meetings", isDirectory: true)
        guard let folders = try? fm.contentsOfDirectory(at: meetings, includingPropertiesForKeys: nil) else { return }
        for folder in folders { MeetingFiles(directory: folder).deleteAudio() }
    }

    func start(event: DingEvent, stopsWhenCallEnds: Bool = false) {
        guard availability == .available else { return }
        switch phase {
        case .idle, .failed: break
        default: return
        }
        warnings = []
        current = nil
        self.event = event
        guard let root else {
            phase = .failed(.couldNotStart)
            return
        }
        let files = MeetingFiles.unused(root: root, eventID: event.id)
        self.files = files
        let run = Run(files: files)
        run.stopsWhenCallEnds = stopsWhenCallEnds
        self.run = run
        incomplete.append(run)
        do {
            try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        } catch {
            fail(run, .couldNotStart)
            return
        }
        phase = .starting
        do {
            run.process = try launcher.launch(
                arguments: ["record", "--dir", files.directory.path],
                onOutput: { [weak self] data in self?.received(data, from: run) },
                onError: { [weak self] line in self?.errorLine(line, from: run) },
                onExit: { [weak self] _ in self?.exited(run) }
            )
        } catch {
            fail(run, .couldNotStart)
            return
        }
        run.record = MeetingRecord(
            id: files.directory.lastPathComponent, eventID: event.id, title: event.title, start: event.start,
            end: event.end, invitees: event.invitees.others, calendarTitle: event.calendarTitle,
            service: event.link?.service.displayName, myName: event.invitees.me?.name)
        current = run.record
        if let speech {
            run.preparing = Task { [self] in await openSessions(run, speech) }
        }
    }

    /// Chunks kept while the speech question is open (about two minutes of sound).
    private static let waitingLimit = 2_000

    /// The 3-minute silence stop no longer applies to the run in progress.
    func disableSilenceStop() {
        run?.stopsWhenCallEnds = false
    }

    /// Stops the recording. `reason` is kept on the record when Ding stops it for a cause; the first one counts.
    func stop(reason: TranscriptStopReason? = nil) {
        guard let run, phase == .starting || isRecording else { return }
        if run.stopReason == nil { run.stopReason = reason }
        phase = .stopping
        sendStop(run)
        graceTask?.cancel()
        let grace = stopGrace
        graceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(grace))
            guard !Task.isCancelled else { return }
            self?.graceRanOut(run)
        }
    }

    /// Called when Ding quits: stops the recorder and deletes the audio before returning.
    func shutdown() {
        // Earlier meetings whose voice work is still queued or running: quitting does not wait.
        for files in awaitingVoiceWork.values { files.deleteAudio() }
        awaitingVoiceWork = [:]
        guard let run else { return }
        if run.completed { run.files.deleteAudio() }
        let active = phase == .starting || phase == .stopping || isRecording
        graceTask?.cancel()
        for other in incomplete {
            let isCurrent = other === run
            if active && isCurrent {
                sendStop(other)
                other.process?.terminate()
            }
            if !other.finished {
                other.finished = true
                other.endedAt = other.stoppedAt ?? now()
            }
            complete(other, waitsForWork: false)
        }
        if active { phase = .idle }
    }

    /// The group container the recorder helper shares with Ding, nil when the build has no app group.
    static func defaultRoot(bundle: Bundle = .main, fileManager: FileManager = .default) -> URL? {
        guard let group = bundle.object(forInfoDictionaryKey: DingIPC.appGroupInfoKey) as? String else { return nil }
        return fileManager.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    private var isRecording: Bool {
        if case .recording = phase { true } else { false }
    }

    // MARK: One run

    private func sendStop(_ run: Run) {
        guard !run.stopSent else { return }
        run.stopSent = true
        run.stoppedAt = now()
        run.process?.send("stop")
    }

    /// The recording is over: no more sound is taken. The sessions are finished and the audio deleted after that
    /// (at once when there is no speech engine).
    private func end(_ run: Run) {
        guard !run.finished else { return }
        run.finished = true
        run.endedAt = run.stoppedAt ?? now()
        guard speech != nil, run.record != nil, !(run.prepared && run.sessions.isEmpty) else {
            complete(run)
            return
        }
        Task { [self] in
            // An unanswered permission question must not hold the audio: give the engine a moment, then go on.
            var waited = 0
            while !run.prepared, waited < 60 {
                try? await Task.sleep(for: .milliseconds(50))
                waited += 1
            }
            run.waiting = []
            if !run.prepared, var record = run.record, record.speechNote == nil {
                // The speech question is still open: nothing was attempted, so say what is needed.
                record.speechNote = .notAuthorized
                update(run, record)
            }
            var failed = false
            for track in [RecorderTrack.me, .them] {
                guard let session = run.sessions[track] else { continue }
                await session.finish()
                failed = failed || session.failed
            }
            if failed, var record = run.record, record.lines.isEmpty, record.speechNote == nil {
                record.speechNote = .unavailable
                update(run, record)
            }
            complete(run)
        }
    }

    /// The run's record becomes final and its audio goes, once: after `afterFinished` has returned, unless Ding is quitting.
    private func complete(_ run: Run, waitsForWork: Bool = true) {
        guard !run.completed else { return }
        run.completed = true
        incomplete.removeAll { $0 === run }
        let work = waitsForWork ? afterFinished : nil
        guard var record = run.record else {
            run.files.deleteAudio()
            return
        }
        if work == nil { run.files.deleteAudio() }
        record.isFinal = true
        record.stopReason = run.stopReason
        record.end = run.endedAt ?? now()
        update(run, record)
        onFinished?(record)
        if let work {
            let final = record
            let key = run.files.directory.path
            awaitingVoiceWork[key] = run.files
            Task { @MainActor in
                await work(final)
                awaitingVoiceWork[key] = nil
                run.files.deleteAudio()
            }
        }
    }

    private func update(_ run: Run, _ record: MeetingRecord) {
        run.record = record
        if run === self.run { current = record }
    }

    private func openSessions(_ run: Run, _ speech: SpeechTranscribing) async {
        let problem = await speech.prepare()
        run.prepared = true
        guard !run.completed, var record = run.record else { return }
        guard problem == nil else {
            record.speechNote = problem
            update(run, record)
            run.waiting = []
            return
        }
        for track in [RecorderTrack.me, .them] {
            run.sessions[track] = speech.makeSession(track: track) { [weak self] lines in self?.add(lines, to: run) }
        }
        run.opened = true
        for chunk in run.waiting { run.sessions[chunk.track]?.append(chunk) }
        run.waiting = []
    }

    private func add(_ lines: [TranscriptLine], to run: Run) {
        guard !run.completed, var record = run.record else { return }
        record.lines = TranscriptFormat.merge(record.lines, adding: lines)
        update(run, record)
        if !lines.isEmpty { onLines?(lines) }
        let them = lines.filter { $0.track == .them }
        if !them.isEmpty { onThemLines?(them) }
    }

    private func fail(_ run: Run, _ failure: RecorderFailure) {
        end(run)
        if run === self.run { phase = .failed(failure) }
    }

    private func received(_ data: Data, from run: Run) {
        let frames = run.parser.feed(data)
        let chunks = run.parser.takeChunks()
        for chunk in chunks { run.callSound.feed(chunk) }
        if !run.finished, speech != nil, run.record?.speechNote == nil {
            for chunk in chunks {
                if run.opened {
                    run.sessions[chunk.track]?.append(chunk)
                } else if run.waiting.count < Self.waitingLimit {
                    run.waiting.append(chunk)
                }
            }
        }
        guard run === self.run, !run.finished else { return }
        if !frames.isEmpty {
            if phase == .starting { phase = .recording(since: now()) }
            for case .warning(let warning) in frames { warnings.insert(warning) }
        }
        // Judged on every output, since sound can arrive in a write of its own, after its header.
        if run.callSound.isSilent { warnings.insert(.noCallSound) } else { warnings.remove(.noCallSound) }
        if run.stopsWhenCallEnds, run.callSound.callHasEnded { stop() }
    }

    private func errorLine(_ line: String, from run: Run) {
        guard line.hasPrefix("no microphone access") else { return }
        run.sawMicRefusal = true
        if run === self.run, !run.finished { warnings.insert(.micRefused) }
    }

    private func exited(_ run: Run) {
        let wasFinished = run.finished
        end(run)
        guard run === self.run, !wasFinished else { return }
        graceTask?.cancel()
        switch phase {
        case .starting, .recording: phase = .failed(run.sawMicRefusal ? .microphoneDenied : .endedUnexpectedly)
        case .stopping: phase = .idle
        default: break
        }
    }

    private func graceRanOut(_ run: Run) {
        guard run === self.run, phase == .stopping, !run.finished else { return }
        run.process?.terminate()
        end(run)
        phase = .idle
    }
}
