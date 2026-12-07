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

/// Records one meeting at a time through the recorder helper. The audio is a working file: it is deleted as soon
/// as a recording is over, whatever ended it. Each launch is its own run with its own folder, and what an
/// earlier run reports late only deletes that run's own audio.
@MainActor @Observable
final class MeetingRecorder {
    @MainActor private final class Run {
        let files: MeetingFiles
        var process: RecorderProcess?
        var parser = RecorderFrameParser()
        var sawMicRefusal = false
        var stopSent = false
        var finished = false
        init(files: MeetingFiles) { self.files = files }
    }

    let launcher: RecorderLaunching
    private(set) var phase: RecorderPhase = .idle
    private(set) var warnings: Set<RecorderWarning> = []
    private(set) var files: MeetingFiles?
    private(set) var event: DingEvent?
    let availability: RecorderAvailability

    @ObservationIgnored private let root: URL?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let stopGrace: TimeInterval
    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var graceTask: Task<Void, Never>?

    init(launcher: RecorderLaunching, root: URL?, availability: RecorderAvailability = .available,
         now: @escaping () -> Date = Date.init, stopGrace: TimeInterval = 10) {
        self.launcher = launcher
        self.root = root
        self.availability = availability
        self.now = now
        self.stopGrace = stopGrace
        if let root { Self.deleteLeftoverAudio(root: root) }
    }

    /// Audio left by a crash of Ding: every .m4a under root/Meetings goes, no folder and no other file.
    private static func deleteLeftoverAudio(root: URL) {
        let fm = FileManager.default
        let meetings = root.appendingPathComponent("Meetings", isDirectory: true)
        guard let folders = try? fm.contentsOfDirectory(at: meetings, includingPropertiesForKeys: nil) else { return }
        for folder in folders { MeetingFiles(directory: folder).deleteAudio() }
    }

    func start(event: DingEvent) {
        guard availability == .available else { return }
        switch phase {
        case .idle, .failed: break
        default: return
        }
        warnings = []
        self.event = event
        guard let root else {
            phase = .failed(.couldNotStart)
            return
        }
        let files = MeetingFiles.unused(root: root, eventID: event.id)
        self.files = files
        let run = Run(files: files)
        self.run = run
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
        }
    }

    func stop() {
        guard let run, phase == .starting || isRecording else { return }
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
        guard let run, phase == .starting || phase == .stopping || isRecording else { return }
        sendStop(run)
        graceTask?.cancel()
        run.process?.terminate()
        finish(run)
        phase = .idle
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
        run.process?.send("stop")
    }

    private func finish(_ run: Run) {
        run.finished = true
        run.files.deleteAudio()
    }

    private func fail(_ run: Run, _ failure: RecorderFailure) {
        finish(run)
        if run === self.run { phase = .failed(failure) }
    }

    private func received(_ data: Data, from run: Run) {
        let frames = run.parser.feed(data)
        guard run === self.run, !run.finished, !frames.isEmpty else { return }
        if phase == .starting { phase = .recording(since: now()) }
        for case .warning(let warning) in frames { warnings.insert(warning) }
    }

    private func errorLine(_ line: String, from run: Run) {
        guard line.hasPrefix("no microphone access") else { return }
        run.sawMicRefusal = true
        if run === self.run, !run.finished { warnings.insert(.micRefused) }
    }

    private func exited(_ run: Run) {
        let wasFinished = run.finished
        finish(run)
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
        finish(run)
        phase = .idle
    }
}
