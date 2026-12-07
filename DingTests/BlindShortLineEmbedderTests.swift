import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindShortLineEmbedderTests: IsolatedDefaultsTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
        func bump() { lock.lock(); n += 1; lock.unlock() }
    }

    func testShortFinalLineStoresEmptyPrintsWithoutAskingForTheEmbedder() async {
        let store = FakeVoiceStore()
        store.lines.append(TranscriptLine(startMs: 0, endMs: 300, track: .them, text: "ok"))
        let counter = Counter()
        let embedder = FakeVoiceEmbedder()
        let voices = MeetingVoices(embedder: { counter.bump(); return embedder }, audio: FakeThemAudio(),
                                   isEnabled: { true }, store: store)
        let line = VoiceLine(id: "them-0", startMs: 0, endMs: 300)
        XCTAssertLessThan(line.durationMs, VoiceConstants.minUsedLineMs, "Setup: the line must be shorter than the minimum")

        voices.lineFinalized(line)

        let deadline = Date().addingTimeInterval(5)
        while store.prints(lineID: "them-0") == nil && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(store.prints(lineID: "them-0")?.count, 0,
                       "Expected an empty array of prints stored for the short line")
        XCTAssertEqual(counter.value, 0,
                       "Expected the embedder to not be asked for when a short line is finalized, but it was asked \(counter.value) time(s)")
        XCTAssertEqual(embedder.embedCount, 0, "Expected no embedding for a line with no window")
    }
}
