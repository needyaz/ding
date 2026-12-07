import Foundation
import DingCore
@testable import Ding

/// Stands in for the voice model: a print that has a 1 at the index given by the first sample.
final class FakeVoiceEmbedder: VoiceEmbedding, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private(set) var embedCount: Int {
        get { lock.lock(); defer { lock.unlock() }; return count }
        set { lock.lock(); count = newValue; lock.unlock() }
    }
    var error: Error?
    var onEmbed: (() -> Void)?

    init() {}

    func embed(samples: [Float]) throws -> VoicePrint {
        lock.lock()
        count += 1
        lock.unlock()
        onEmbed?()
        if let error { throw error }
        var values = [Float](repeating: 0, count: 8)
        values[min(7, max(0, Int(samples.first ?? 0)))] = 1
        return VoicePrint(values: values)
    }
}
