import XCTest
import DingCore
@testable import Ding

/// Holds a start open until the test answers it, like an engine that takes time to come up.
private final class StartGate {
    private let lock = NSLock()
    private var answer: Bool?
    private var waiting: CheckedContinuation<Bool, Never>?

    func wait() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let ready = lock.withLock { () -> Bool? in
                if let answer { return answer }
                waiting = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }

    func open(_ ok: Bool) {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            answer = ok
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume(returning: ok)
    }
}

/// Records what a feed passes on, from whichever thread it is called on.
private final class Passed {
    private let lock = NSLock()
    private var chunks: [PcmChunk] = []

    var starts: [Int] { lock.withLock { chunks.map(\.startMs) } }

    func add(_ chunk: PcmChunk) { lock.withLock { chunks.append(chunk) } }
}

final class ChunkFeedTests: XCTestCase {
    private func chunk(_ startMs: Int) -> PcmChunk {
        PcmChunk(track: .me, startMs: startMs, samples: [0.5, -0.5])
    }

    func testChunksHeldWhileTheEngineStartsArePassedOnInOrderOnceItIsUp() async {
        let gate = StartGate()
        let passed = Passed()
        let feed = ChunkFeed(start: { await gate.wait() }, feed: { passed.add($0) })
        feed.append(chunk(0))
        feed.append(chunk(100))
        XCTAssertEqual(feed.pendingCount, 2)
        XCTAssertEqual(passed.starts, [])
        gate.open(true)
        await feed.finish()
        XCTAssertEqual(passed.starts, [0, 100])
        XCTAssertEqual(feed.pendingCount, 0)
        XCTAssertFalse(feed.failed)
    }

    func testAFailedStartReleasesHeldChunksAndDropsLaterOnes() async {
        let gate = StartGate()
        let passed = Passed()
        let feed = ChunkFeed(start: { await gate.wait() }, feed: { passed.add($0) })
        for ms in 0..<50 { feed.append(chunk(ms * 100)) }
        XCTAssertEqual(feed.pendingCount, 50)
        gate.open(false)
        await feed.finish()
        XCTAssertTrue(feed.failed)
        XCTAssertEqual(feed.pendingCount, 0)
        for ms in 50..<60 { feed.append(chunk(ms * 100)) }
        XCTAssertEqual(feed.pendingCount, 0)
        XCTAssertEqual(passed.starts, [])
    }
}
