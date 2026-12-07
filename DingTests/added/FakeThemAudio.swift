import Foundation
@testable import Ding

/// Stands in for the other side's recording: samples from an in-memory table, or nothing.
final class FakeThemAudio: ThemAudioSource, @unchecked Sendable {
    private struct Range { let voice: Int; let startMs: Int; let endMs: Int }
    private let lock = NSLock()
    private var ranges: [Range] = []
    var onSamples: ((Int, Int) -> Void)?

    init() {}

    /// From now on audio of this voice (0...7) exists between the two times.
    func add(voice: Int, startMs: Int, endMs: Int) {
        lock.lock()
        ranges.append(Range(voice: voice, startMs: startMs, endMs: endMs))
        lock.unlock()
    }

    func samples(startMs: Int, endMs: Int) -> [Float]? {
        onSamples?(startMs, endMs)
        lock.lock()
        let hit = ranges.first { $0.startMs <= startMs && endMs <= $0.endMs }
        lock.unlock()
        guard let hit else { return nil }
        return [Float](repeating: Float(hit.voice), count: max(0, (endMs - startMs) * 16))
    }
}
