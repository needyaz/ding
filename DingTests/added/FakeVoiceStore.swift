import Foundation
import DingCore
@testable import Ding

/// Keeps a meeting's lines in memory for the voice work.
@MainActor
final class FakeVoiceStore: VoiceStore {
    var lines: [TranscriptLine] = []

    nonisolated init() {}

    func themLines() -> [VoiceLine] {
        lines.filter { $0.track == .them }.map { VoiceLine(id: $0.id, startMs: $0.startMs, endMs: $0.endMs) }
    }

    func prints(lineID: String) -> [VoicePrint]? {
        lines.first { $0.id == lineID }?.prints
    }

    func setPrints(_ prints: [VoicePrint], lineID: String) throws {
        guard let i = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[i].prints = prints
    }

    func setSpeakerNumber(_ number: Int?, lineID: String) throws {
        guard let i = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[i].speakerNumber = number
    }
}
