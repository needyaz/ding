import AVFoundation
import Speech
import DingCore

protocol SpeechTranscribing: AnyObject {
    /// Which problem, if any, stops transcription on this Mac. May ask macOS for permission the first time.
    func prepare() async -> SpeechProblem?
    /// Starts a session for one track. `onLines` gets new recognised lines (times relative to the recording start).
    func makeSession(track: RecorderTrack, onLines: @escaping @MainActor ([TranscriptLine]) -> Void) -> SpeechSession
}

protocol SpeechSession: AnyObject {
    /// True when recognition itself broke (as opposed to hearing nothing).
    var failed: Bool { get }
    /// Live sound.
    func append(_ chunk: PcmChunk)
    /// Flushes; all remaining lines are delivered before it returns.
    func finish() async
}

extension SpeechSession {
    var failed: Bool { false }
}

/// Apple's speech recognition, on this Mac only: it never downloads a model and never sends sound away.
final class AppleSpeechTranscriber: SpeechTranscribing {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: RecorderFrameParser.sampleRate,
                                      channels: 1, interleaved: false)!

    func prepare() async -> SpeechProblem? {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { return .notAuthorized }
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return await AnalyzerSession.locale() == nil ? .unavailable : nil }
        #endif
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition
        else { return .unavailable }
        return nil
    }

    func makeSession(track: RecorderTrack, onLines: @escaping @MainActor ([TranscriptLine]) -> Void) -> SpeechSession {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return AnalyzerSession(track: track, onLines: onLines) }
        #endif
        return RecognizerSession(track: track, onLines: onLines)
    }

    /// The samples of a chunk as a buffer in the rate the helper delivers.
    static func buffer(_ chunk: PcmChunk) -> AVAudioPCMBuffer? {
        guard !chunk.samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk.samples.count))
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(chunk.samples.count)
        chunk.samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: chunk.samples.count) }
        return buffer
    }
}

/// Before macOS 26: `SFSpeechRecognizer`, on the Mac only. Partial results are on, so lines settle while the
/// meeting runs: a pause in speech closes a line, and a request that has run a while is ended at the next sound
/// and a new one started. Times are the request's first chunk plus the recognizer's time.
private final class RecognizerSession: SpeechSession {
    private static let pauseSeconds = 0.8
    private static let requestLimitMs = 45_000

    private final class Request {
        let request = SFSpeechAudioBufferRecognitionRequest()
        let offsetMs: Int
        var emitted = 0
        var silentMs = 0
        init(offsetMs: Int) { self.offsetMs = offsetMs }
    }

    private static let silenceLevel: Float = 0.01

    private static func isLoud(_ chunk: PcmChunk) -> Bool {
        guard !chunk.samples.isEmpty else { return false }
        let energy = chunk.samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.samples.count)
        return energy.squareRoot() >= silenceLevel
    }

    private let track: RecorderTrack
    private let onLines: @MainActor ([TranscriptLine]) -> Void
    private let recognizer = SFSpeechRecognizer()
    private var current: Request?
    private var pendingFinals = 0
    private var failedFlag = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let lock = NSLock()

    init(track: RecorderTrack, onLines: @escaping @MainActor ([TranscriptLine]) -> Void) {
        self.track = track
        self.onLines = onLines
    }

    var failed: Bool { lock.withLock { failedFlag } }

    private static func chunkMs(_ chunk: PcmChunk) -> Int {
        Int(Double(chunk.samples.count) * 1000 / RecorderFrameParser.sampleRate)
    }

    func append(_ chunk: PcmChunk) {
        guard let buffer = AppleSpeechTranscriber.buffer(chunk), let recognizer else { return }
        let loud = Self.isLoud(chunk)
        let step = Self.chunkMs(chunk)
        // Partial results carry no usable times, so the sound itself closes a line: a pause ends the request
        // and its result is delivered, and the next speech starts a new one.
        let next = lock.withLock { () -> (Request, Bool)? in
            if let current {
                current.silentMs = loud ? 0 : current.silentMs + step
                if current.silentMs >= Int(Self.pauseSeconds * 1000) || chunk.startMs - current.offsetMs >= Self.requestLimitMs {
                    current.request.endAudio()
                    self.current = nil
                } else {
                    return (current, false)
                }
            }
            guard loud else { return nil }
            let fresh = Request(offsetMs: chunk.startMs)
            fresh.request.requiresOnDeviceRecognition = true
            fresh.request.shouldReportPartialResults = true
            current = fresh
            pendingFinals += 1
            return (fresh, true)
        }
        guard let (request, isNew) = next else { return }
        if isNew {
            let (track, offset) = (self.track, request.offsetMs)
            recognizer.recognitionTask(with: request.request) { [weak self] result, error in
                guard let self else { return }
                let done = result?.isFinal == true || error != nil
                if let result {
                    let lines = lock.withLock { () -> [TranscriptLine] in
                        let all = Self.lines(from: result, track: track, offsetMs: offset)
                        let settled = done ? all.count : max(0, all.count - 1)
                        defer { request.emitted = max(request.emitted, settled) }
                        return settled > request.emitted ? Array(all[request.emitted..<settled]) : []
                    }
                    if !lines.isEmpty { Task { @MainActor in self.onLines(lines) } }
                }
                if done {
                    if let error, (error as NSError).code != 1110 { lock.withLock { self.failedFlag = true } }
                    self.ended()
                }
            }
        }
        request.request.append(buffer)
    }

    func finish() async {
        lock.withLock { current?.request.endAudio(); current = nil }
        await withCheckedContinuation { continuation in
            let done = lock.withLock { () -> Bool in
                if pendingFinals == 0 { return true }
                waiters.append(continuation)
                return false
            }
            if done { continuation.resume() }
        }
        // Lines are handed to the main actor from the result callback; let them land before returning.
        await MainActor.run {}
    }

    private func ended() {
        let toResume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            pendingFinals -= 1
            if pendingFinals > 0 { return [] }
            defer { waiters = [] }
            return waiters
        }
        toResume.forEach { $0.resume() }
    }

    /// One line per stretch of speech: a gap of `pauseSeconds` between words starts the next line.
    private static func lines(from result: SFSpeechRecognitionResult, track: RecorderTrack, offsetMs: Int) -> [TranscriptLine] {
        var groups: [[SFTranscriptionSegment]] = []
        for segment in result.bestTranscription.segments {
            if let last = groups.last?.last, segment.timestamp - (last.timestamp + last.duration) < pauseSeconds {
                groups[groups.count - 1].append(segment)
            } else {
                groups.append([segment])
            }
        }
        return groups.compactMap { group in
            let text = group.map(\.substring).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = group.first, let last = group.last, !text.isEmpty else { return nil }
            let start = offsetMs + Int(first.timestamp * 1000)
            let end = offsetMs + Int((last.timestamp + last.duration) * 1000)
            return TranscriptLine(startMs: start, endMs: max(start, end), track: track, text: text)
        }
    }
}

#if compiler(>=6.2)
/// macOS 26: `SpeechAnalyzer` with a `SpeechTranscriber`, only for a language already installed on this Mac.
@available(macOS 26, *)
private final class AnalyzerSession: SpeechSession {
    private let track: RecorderTrack
    private let onLines: @MainActor ([TranscriptLine]) -> Void
    private let lock = NSLock()
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var format: AVAudioFormat?
    private var nextFrame: Int64 = 0
    private let chunks: AsyncStream<PcmChunk>
    private let chunkInput: AsyncStream<PcmChunk>.Continuation
    private var feeder: Task<Void, Never>?
    private var failedFlag = false

    var failed: Bool { lock.withLock { failedFlag } }

    init(track: RecorderTrack, onLines: @escaping @MainActor ([TranscriptLine]) -> Void) {
        self.track = track
        self.onLines = onLines
        (chunks, chunkInput) = AsyncStream<PcmChunk>.makeStream()
        // One task takes the chunks in order, once the analyzer is up.
        feeder = Task { [weak self] in
            guard let self else { return }
            guard await start() else {
                lock.withLock { self.failedFlag = true }
                return
            }
            for await chunk in chunks { feed(chunk) }
        }
    }

    /// The installed language that matches the Mac's own, nil when there is none.
    static func locale() async -> Locale? {
        let installed = await SpeechTranscriber.installedLocales
        let wanted = Locale.current
        let language = wanted.language.languageCode?.identifier
        return installed.first { $0.identifier(.bcp47) == wanted.identifier(.bcp47) }
            ?? installed.first { $0.language.languageCode?.identifier == language }
    }

    private func start() async -> Bool {
        guard let locale = await Self.locale() else { return false }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return false }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let (track, onLines) = (self.track, self.onLines)
        let results = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let start = Int((CMTimeGetSeconds(result.range.start) * 1000).rounded())
                    let end = Int((CMTimeGetSeconds(CMTimeRangeGetEnd(result.range)) * 1000).rounded())
                    let line = TranscriptLine(startMs: start, endMs: max(start, end), track: track, text: text)
                    await onLines([line])
                }
            } catch {
                if !Task.isCancelled { self.lock.withLock { self.failedFlag = true } }
            }
        }
        do { try await analyzer.start(inputSequence: stream) } catch {
            results.cancel()
            return false
        }
        lock.withLock {
            self.analyzer = analyzer
            self.input = continuation
            self.results = results
            self.format = format
            self.converter = format == AppleSpeechTranscriber.format ? nil : AVAudioConverter(from: AppleSpeechTranscriber.format, to: format)
        }
        return true
    }

    func append(_ chunk: PcmChunk) { chunkInput.yield(chunk) }

    private func feed(_ chunk: PcmChunk) {
        guard let buffer = AppleSpeechTranscriber.buffer(chunk) else { return }
        lock.withLock {
                guard let input, let format else { return }
                var out = buffer
                if let converter {
                    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 16
                    guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
                    var supplied = false
                    var error: NSError?
                    converter.convert(to: converted, error: &error) { _, status in
                        if supplied { status.pointee = .noDataNow; return nil }
                        supplied = true
                        status.pointee = .haveData
                        return buffer
                    }
                    guard error == nil, converted.frameLength > 0 else { return }
                    out = converted
                }
                let rate = format.sampleRate
                let wanted = Int64(Double(chunk.startMs) * rate / 1000)
                let at = max(wanted, nextFrame)
                nextFrame = at + Int64(out.frameLength)
                input.yield(AnalyzerInput(buffer: out, bufferStartTime: CMTime(value: at, timescale: CMTimeScale(rate))))
        }
    }

    func finish() async {
        chunkInput.finish()
        await feeder?.value
        let (input, analyzer, results) = lock.withLock { (self.input, self.analyzer, self.results) }
        input?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
    }
}
#endif
