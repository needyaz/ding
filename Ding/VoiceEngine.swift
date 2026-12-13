import AVFoundation
import DingCore

/// Makes one voice print from speech. The real one needs a voice model, which Ding does not have yet.
protocol VoiceEmbedding: AnyObject {
    /// One voice print from mono 16 kHz samples (at least 0.5 s). Throws if the model cannot run.
    func embed(samples: [Float]) throws -> VoicePrint
}

protocol ThemAudioSource: AnyObject {
    /// Mono 16 kHz samples of the `them` track between the two times, or nil if that audio is not available.
    func samples(startMs: Int, endMs: Int) -> [Float]?
}

/// Reads the other side's track of the meeting being recorded (`MeetingFiles.them`), converted to mono 16 kHz.
final class FileThemAudio: ThemAudioSource, @unchecked Sendable {
    static let sampleRate = 16_000.0

    private let lock = NSLock()
    private var files: MeetingFiles?

    init(files: MeetingFiles? = nil) { self.files = files }

    /// The recording whose audio is read from now on.
    func use(_ files: MeetingFiles?) {
        lock.lock()
        self.files = files
        lock.unlock()
    }

    func samples(startMs: Int, endMs: Int) -> [Float]? {
        lock.lock()
        let files = self.files
        lock.unlock()
        guard let files, endMs > startMs, startMs >= 0,
              let file = try? AVAudioFile(forReading: files.them),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: target) else { return nil }
        let rate = file.processingFormat.sampleRate
        let from = AVAudioFramePosition(Double(startMs) / 1000 * rate)
        let count = AVAudioFrameCount(Double(endMs - startMs) / 1000 * rate)
        guard from + AVAudioFramePosition(count) <= file.length, count > 0,
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return nil }
        file.framePosition = from
        do { try file.read(into: input, frameCount: count) } catch { return nil }
        let wanted = Int(Double(endMs - startMs) / 1000 * Self.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(wanted + 1024)) else { return nil }
        var supplied = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            if supplied { status.pointee = .endOfStream; return nil }
            supplied = true
            status.pointee = .haveData
            return input
        }
        guard failure == nil, let data = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}

/// The real voice embedder: NVIDIA TitaNet Large run by sherpa-onnx, both bundled in the app.
final class SherpaVoiceEmbedder: VoiceEmbedding, @unchecked Sendable {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private let lock = NSLock()
    private var extractor: OpaquePointer?

    /// The bundle that carries the model under Voices: the app's own, unless a test points at the built app.
    private let bundle: Bundle

    init(bundle: Bundle = .main) { self.bundle = bundle }

    deinit {
        if let extractor { SherpaOnnxDestroySpeakerEmbeddingExtractor(extractor) }
    }

    func embed(samples: [Float]) throws -> VoicePrint {
        lock.lock()
        defer { lock.unlock() }
        let extractor = try loadedExtractor()
        guard let stream = SherpaOnnxSpeakerEmbeddingExtractorCreateStream(extractor) else {
            throw Failure(description: "The voice model made no stream.")
        }
        defer { SherpaOnnxDestroyOnlineStream(stream) }
        samples.withUnsafeBufferPointer {
            SherpaOnnxOnlineStreamAcceptWaveform(stream, Int32(FileThemAudio.sampleRate), $0.baseAddress, Int32($0.count))
        }
        SherpaOnnxOnlineStreamInputFinished(stream)
        guard SherpaOnnxSpeakerEmbeddingExtractorIsReady(extractor, stream) != 0 else {
            throw Failure(description: "The audio is too short for a voice print.")
        }
        guard let raw = SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(extractor, stream) else {
            throw Failure(description: "The voice model made no voice print.")
        }
        defer { SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(raw) }
        let count = Int(SherpaOnnxSpeakerEmbeddingExtractorDim(extractor))
        return VoicePrint(values: Array(UnsafeBufferPointer(start: raw, count: count)))
    }

    /// Loads the bundled model on first use. Called with the lock held.
    private func loadedExtractor() throws -> OpaquePointer {
        if let extractor { return extractor }
        guard let path = bundle.path(forResource: "titanet-large-en", ofType: "onnx", inDirectory: "Voices") else {
            throw Failure(description: "The voice model is not in the app.")
        }
        let created: OpaquePointer? = path.withCString { model in
            "cpu".withCString { provider in
                var config = SherpaOnnxSpeakerEmbeddingExtractorConfig(
                    model: model, num_threads: Int32(min(4, ProcessInfo.processInfo.activeProcessorCount)),
                    debug: 0, provider: provider)
                return SherpaOnnxCreateSpeakerEmbeddingExtractor(&config)
            }
        }
        guard let created else { throw Failure(description: "The voice model could not be loaded.") }
        extractor = created
        return created
    }
}
