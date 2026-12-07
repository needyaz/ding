import Foundation
import DingCore
@testable import Ding

/// Stands in for Apple's speech recognition: nothing is recognised until a test says so.
final class FakeSpeechTranscriber: SpeechTranscribing {
    var problem: SpeechProblem?
    private(set) var prepared = 0
    private(set) var sessions: [FakeSpeechSession] = []

    init() {}

    /// While true, `prepare()` stays open like macOS's unanswered permission question.
    var holdsPrepare = false

    func prepare() async -> SpeechProblem? {
        prepared += 1
        while holdsPrepare { try? await Task.sleep(for: .milliseconds(10)) }
        return problem
    }

    func makeSession(track: RecorderTrack, onLines: @escaping @MainActor ([TranscriptLine]) -> Void) -> SpeechSession {
        let session = FakeSpeechSession(track: track, onLines: onLines)
        sessions.append(session)
        return session
    }
}

final class FakeSpeechSession: SpeechSession {
    let track: RecorderTrack
    private(set) var chunks: [PcmChunk] = []
    private(set) var finished = false
    /// While true, `finish()` waits for `releaseFinish()`.
    var holdsFinish = false
    /// Runs when `finish()` is called, before it waits or returns.
    var onFinish: (() -> Void)?
    private let onLines: @MainActor ([TranscriptLine]) -> Void
    private let lock = NSLock()
    private var held: CheckedContinuation<Void, Never>?

    init(track: RecorderTrack, onLines: @escaping @MainActor ([TranscriptLine]) -> Void) {
        self.track = track
        self.onLines = onLines
    }

    func append(_ chunk: PcmChunk) { chunks.append(chunk) }

    func finish() async {
        onFinish?()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let wait = lock.withLock { () -> Bool in
                if holdsFinish { held = continuation }
                return holdsFinish
            }
            if !wait { continuation.resume() }
        }
        lock.withLock { finished = true }
    }

    @MainActor func say(_ lines: [TranscriptLine]) { onLines(lines) }

    @MainActor func releaseFinish() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            holdsFinish = false
            defer { held = nil }
            return held
        }
        waiting?.resume()
    }
}
