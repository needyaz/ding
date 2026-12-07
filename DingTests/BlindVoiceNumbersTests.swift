import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindVoiceNumbersTests: IsolatedDefaultsTestCase {
    private struct Boom: Error {}

    /// Two voices: voice 0 speaks 10 s over two lines, voice 1 speaks 8 s over two lines; plus a `me` line.
    private func scene() -> (FakeVoiceStore, FakeThemAudio) {
        let store = FakeVoiceStore()
        let audio = FakeThemAudio()
        let spans: [(Int, Int, Int)] = [(0, 0, 5000), (1, 5500, 9500), (0, 10_000, 15_000), (1, 16_000, 20_000)]
        for (voice, s, e) in spans {
            store.lines.append(TranscriptLine(startMs: s, endMs: e, track: .them, text: "t\(s)"))
            audio.add(voice: voice, startMs: s, endMs: e)
        }
        store.lines.append(TranscriptLine(startMs: 2000, endMs: 4000, track: .me, text: "mine"))
        return (store, audio)
    }

    private func voices(_ store: FakeVoiceStore, _ audio: FakeThemAudio, embedder: FakeVoiceEmbedder?,
                        enabled: Bool = true) -> MeetingVoices {
        MeetingVoices(embedder: { embedder }, audio: audio, isEnabled: { enabled }, store: store)
    }

    func testTwoVoicesGetNumbersAndMeLinesGetNone() async {
        let (store, audio) = scene()
        let v = voices(store, audio, embedder: FakeVoiceEmbedder())
        XCTAssertEqual(v.status, .idle, "Expected idle before the meeting ends")
        await v.meetingEnded()
        XCTAssertEqual(v.status, .idle, "Expected idle once grouping is done")
        let themNumbers = store.lines.filter { $0.track == .them }.map(\.speakerNumber)
        XCTAssertEqual(themNumbers, [1, 2, 1, 2], "Expected the voice with more speech to be Speaker 1 and the other Speaker 2")
        XCTAssertNil(store.lines.first { $0.track == .me }?.speakerNumber, "Expected the me line to have no speaker number")
        XCTAssertTrue(store.lines.filter { $0.track == .them }.allSatisfy { ($0.prints ?? []).count > 0 },
                      "Expected every them line to keep its voice prints")
        XCTAssertNil(store.lines.first { $0.track == .me }?.prints, "Expected the me line never to be printed")
    }

    func testLineFinalizedDuringTheMeetingIsNotPrintedAgain() async {
        let (store, audio) = scene()
        let embedder = FakeVoiceEmbedder()
        let v = voices(store, audio, embedder: embedder)
        let first = store.lines[0]
        v.lineFinalized(VoiceLine(id: first.id, startMs: first.startMs, endMs: first.endMs))
        await v.meetingEnded()
        let afterOne = embedder.embedCount
        XCTAssertGreaterThan(afterOne, 0, "Expected prints to be made")
        let (store2, audio2) = scene()
        let embedder2 = FakeVoiceEmbedder()
        await voices(store2, audio2, embedder: embedder2).meetingEnded()
        XCTAssertEqual(afterOne, embedder2.embedCount,
                       "Expected a line printed during the meeting not to be printed again at the end")
    }

    func testSwitchedOffOrNoEmbedderDoesNothing() async {
        let (store, audio) = scene()
        let embedder = FakeVoiceEmbedder()
        let off = voices(store, audio, embedder: embedder, enabled: false)
        await off.meetingEnded()
        XCTAssertEqual(embedder.embedCount, 0, "Expected no voice prints when the setting is off")
        XCTAssertEqual(off.status, .idle, "Expected idle when the setting is off")
        XCTAssertTrue(store.lines.allSatisfy { $0.speakerNumber == nil && $0.prints == nil },
                      "Expected nothing written when the setting is off")

        let none = voices(store, audio, embedder: nil)
        await none.meetingEnded()
        XCTAssertEqual(none.status, .idle, "Expected idle when there is no embedder")
        XCTAssertTrue(store.lines.allSatisfy { $0.speakerNumber == nil && $0.prints == nil },
                      "Expected nothing written when there is no embedder")
    }

    func testThrowingEmbedderFailsAndLeavesLinesUnnumbered() async {
        let (store, audio) = scene()
        let embedder = FakeVoiceEmbedder()
        embedder.error = Boom()
        let v = voices(store, audio, embedder: embedder)
        await v.meetingEnded()
        XCTAssertEqual(v.status, .failed, "Expected failed when the embedder throws")
        XCTAssertTrue(store.lines.allSatisfy { $0.speakerNumber == nil }, "Expected no speaker numbers after a failure")
    }

    func testSettingDefaultsOnAndTranscriptRowsShowSpeaker() {
        XCTAssertTrue(Pref.defaults.bool(forKey: Pref.tellVoicesApart), "Expected Tell voices apart to be on by default")
        let line = TranscriptLine(startMs: 12_000, endMs: 13_000, track: .them, text: "hello", speakerNumber: 2)
        XCTAssertEqual(TranscriptFormat.row(line), "0:12 Speaker 2: hello", "Expected a numbered them line to read Speaker 2")
        let plain = TranscriptLine(startMs: 12_000, endMs: 13_000, track: .them, text: "hello")
        XCTAssertEqual(TranscriptFormat.row(plain), "0:12 Others: hello", "Expected an unnumbered them line to read Others")
    }
}
