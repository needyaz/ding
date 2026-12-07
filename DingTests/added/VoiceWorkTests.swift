import XCTest
import DingCore
@testable import Ding

@MainActor
final class VoiceWorkTests: IsolatedDefaultsTestCase {
    private struct Boom: Error {}

    private let embedder = FakeVoiceEmbedder()
    private let audio = FakeThemAudio()
    private let store = FakeVoiceStore()
    nonisolated(unsafe) private var made = 0

    /// Two voices on the other side (voice 1 speaks longer) and a line of the microphone.
    private func meeting() {
        let voiceOf = [1, 4, 1, 4, 1, 4, 1]
        store.lines = voiceOf.indices.map { i in TranscriptLine(startMs: i * 3000, endMs: i * 3000 + 3000, track: .them, text: "t\(i)") }
            + [TranscriptLine(startMs: 2000, endMs: 4000, track: .me, text: "me")]
        for (i, voice) in voiceOf.enumerated() { audio.add(voice: voice, startMs: i * 3000, endMs: i * 3000 + 3000) }
    }

    private func voices(enabled: Bool = true, embedder: VoiceEmbedding? = nil, present: Bool = true) -> MeetingVoices {
        let fake = embedder ?? self.embedder
        return MeetingVoices(embedder: { [self] in made += 1; return present ? fake : nil }, audio: audio,
                             isEnabled: { enabled }, store: store)
    }

    private func number(_ id: String) -> Int? { store.lines.first { $0.id == id }?.speakerNumber }

    func testTwoVoicesGetNumbersOneAndTwoAndMeGetsNone() async {
        meeting()
        let voices = voices()
        await voices.meetingEnded()
        XCTAssertEqual(voices.status, .idle)
        XCTAssertEqual(voices.endedCount, 1)
        let them = store.lines.filter { $0.track == .them }
        XCTAssertEqual(Set(them.compactMap(\.speakerNumber)), [1, 2])
        XCTAssertEqual(number("them-0"), number("them-6000"))
        XCTAssertEqual(number("them-0"), 1, "the voice with more speech is Speaker 1")
        XCTAssertNotEqual(number("them-0"), number("them-3000"))
        XCTAssertNil(number("me-2000"))
        XCTAssertTrue(them.allSatisfy { $0.prints != nil })
        XCTAssertNil(store.lines.first { $0.track == .me }?.prints)
    }

    func testStatusIsWorkingWhileItRuns() async {
        meeting()
        let hold = DispatchSemaphore(value: 0)
        embedder.onEmbed = { hold.wait() }
        let voices = voices()
        let ended = Task { await voices.meetingEnded() }
        for _ in 0..<500 where voices.status != .working { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(voices.status, .working)
        embedder.onEmbed = nil
        for _ in 0..<50 { hold.signal() }
        await ended.value
        XCTAssertEqual(voices.status, .idle)
    }

    func testALineFinalizedEarlyIsPrintedOnce() async {
        meeting()
        let voices = voices()
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        await voices.meetingEnded()
        // 3 s: windows at 0, 750 and 1500 ms
        XCTAssertEqual(store.lines.first { $0.id == "them-0" }?.prints?.count, 3)
        let total = store.lines.filter { $0.track == .them }.compactMap(\.prints).reduce(0) { $0 + $1.count }
        XCTAssertEqual(embedder.embedCount, total)
    }

    func testALineWithNoAudioYetIsPrintedAtTheEnd() async {
        store.lines = [TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "a")]
        let voices = voices()
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        await voices.meetingEnded()
        XCTAssertEqual(voices.status, .failed, "the audio is still not there")
        audio.add(voice: 2, startMs: 0, endMs: 3000)
        await voices.meetingEnded()
        XCTAssertEqual(voices.status, .idle)
        XCTAssertEqual(store.lines[0].prints?.count, 3)
        XCTAssertEqual(store.lines[0].speakerNumber, 1)
    }

    func testSwitchedOffNothingIsMadeOrCreated() async {
        meeting()
        let voices = voices(enabled: false)
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        await voices.meetingEnded()
        XCTAssertEqual(made, 0)
        XCTAssertEqual(embedder.embedCount, 0)
        XCTAssertEqual(voices.status, .idle)
        XCTAssertEqual(voices.endedCount, 1)
        XCTAssertTrue(store.lines.allSatisfy { $0.prints == nil && $0.speakerNumber == nil })
    }

    func testWithNoEmbedderNothingRuns() async {
        meeting()
        let voices = voices(present: false)
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        await voices.meetingEnded()
        XCTAssertEqual(voices.status, .idle)
        XCTAssertTrue(store.lines.allSatisfy { $0.prints == nil && $0.speakerNumber == nil })
    }

    func testAnEmbedderThatThrowsFailsAndLeavesLinesAsTheyWere() async {
        meeting()
        embedder.error = Boom()
        let voices = voices()
        await voices.meetingEnded()
        XCTAssertEqual(voices.status, .failed)
        XCTAssertTrue(store.lines.allSatisfy { $0.speakerNumber == nil })
    }

    func testTheEmbedderIsNotMadeBeforeALineNeedsIt() async {
        meeting()
        let voices = voices()
        XCTAssertEqual(made, 0)
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        await voices.meetingEnded()
        XCTAssertEqual(made, 1)
    }

    func testWithNoEmbedderTheAudioIsNeverRead() async {
        meeting()
        let reads = Reads()
        audio.onSamples = { _, _ in reads.add() }
        let voices = voices(present: false)
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        await voices.meetingEnded()
        XCTAssertEqual(reads.count, 0)
    }

    func testAShortLineIsStoredWithNoPrintsWithoutMakingTheEmbedderOrReadingAudio() async {
        store.lines = [TranscriptLine(startMs: 0, endMs: 300, track: .them, text: "short")]
        let reads = Reads()
        audio.onSamples = { _, _ in reads.add() }
        let voices = voices()
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 300))
        for _ in 0..<500 where store.lines[0].prints == nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.lines[0].prints, [])
        XCTAssertEqual(made, 0)
        XCTAssertEqual(embedder.embedCount, 0)
        XCTAssertEqual(reads.count, 0)
    }

    func testALineWhoseAudioEndsEarlyDoesNotFailTheMeeting() async {
        meeting()
        store.lines.append(TranscriptLine(startMs: 21000, endMs: 24000, track: .them, text: "late"))
        let voices = voices()
        await voices.meetingEnded()
        XCTAssertEqual(voices.status, .idle)
        XCTAssertEqual(number("them-0"), 1)
        XCTAssertNotNil(number("them-21000"))
    }

    func testTheSameLineIdInTwoMeetingsIsPrintedLiveBothTimes() async {
        meeting()
        let voices = voices()
        await voices.meetingEnded()
        store.lines = []
        meeting()
        voices.lineFinalized(VoiceLine(id: "them-0", startMs: 0, endMs: 3000))
        for _ in 0..<500 where store.lines.first(where: { $0.id == "them-0" })?.prints == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.lines.first { $0.id == "them-0" }?.prints?.count, 3)
    }
}

private final class Reads: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add() { lock.lock(); n += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
}
