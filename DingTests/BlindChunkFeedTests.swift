import XCTest
import DingCore
@testable import Ding

private final class FeedProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    private var got: [PcmChunk] = []
    private var starts = 0

    var received: [PcmChunk] { lock.withLock { got } }
    var startCount: Int { lock.withLock { starts } }
    func openGate() { lock.withLock { open = true } }
    func record(_ chunk: PcmChunk) { lock.withLock { got.append(chunk) } }

    /// Reports `result` once the gate is open (at once when `gated` is false).
    func start(gated: Bool, result: Bool) async -> Bool {
        lock.withLock { starts += 1 }
        if gated {
            for _ in 0..<500 {
                if lock.withLock({ open }) { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        return result
    }
}

final class BlindChunkFeedTests: XCTestCase {
    private func chunk(_ ms: Int) -> PcmChunk { PcmChunk(track: .them, startMs: ms, samples: [Float(ms)]) }

    private func waitUntil(_ what: String, _ cond: () -> Bool) async {
        for _ in 0..<300 where !cond() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(cond(), "Expected \(what) within three seconds")
    }

    func testChunksWaitForTheEngineThenArriveInOrder() async {
        let probe = FeedProbe()
        let feed = ChunkFeed(start: { await probe.start(gated: true, result: true) }, feed: { probe.record($0) })
        for ms in 0..<5 { feed.append(chunk(ms)) }
        XCTAssertEqual(feed.pendingCount, 5, "Expected five chunks held while the engine is starting")
        XCTAssertTrue(probe.received.isEmpty, "Expected nothing fed before the engine is up")
        XCTAssertFalse(feed.failed, "Expected no failure while the engine is starting")
        probe.openGate()
        feed.append(chunk(5))
        await feed.finish()
        XCTAssertEqual(probe.received.map(\.startMs), [0, 1, 2, 3, 4, 5], "Expected every chunk fed in order")
        XCTAssertEqual(feed.pendingCount, 0, "Expected nothing held after finish")
        XCTAssertEqual(probe.startCount, 1, "Expected the engine to be started once")
        XCTAssertFalse(feed.failed)
    }

    func testFailedStartReleasesHeldChunksAndKeepsNoMore() async {
        let probe = FeedProbe()
        let feed = ChunkFeed(start: { await probe.start(gated: true, result: false) }, feed: { probe.record($0) })
        for ms in 0..<50 { feed.append(chunk(ms)) }
        XCTAssertEqual(feed.pendingCount, 50, "Expected the chunks held while the engine is starting")
        probe.openGate()
        await waitUntil("the failure to show") { feed.failed }
        XCTAssertEqual(feed.pendingCount, 0, "Expected held chunks released once the engine failed")
        for ms in 50..<1050 { feed.append(chunk(ms)) }
        XCTAssertEqual(feed.pendingCount, 0, "Expected later chunks not to pile up after the engine failed")
        await feed.finish()
        XCTAssertTrue(probe.received.isEmpty, "Expected no chunk fed after a failed start")
    }
}
