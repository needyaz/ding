import XCTest
import DingCore
@testable import Ding

final class BlindTranscriptCoreTests: XCTestCase {
    private func line(_ ms: Int, _ track: RecorderTrack, _ text: String, end: Int? = nil) -> TranscriptLine {
        TranscriptLine(startMs: ms, endMs: end ?? ms + 500, track: track, text: text)
    }

    func testClockAndRowFormats() {
        XCTAssertEqual(TranscriptFormat.clock(ms: 12_000), "0:12", "Expected 12 seconds to read 0:12")
        XCTAssertEqual(TranscriptFormat.clock(ms: 3_723_000), "1:02:03", "Expected 3723 seconds to read 1:02:03")
        XCTAssertEqual(TranscriptFormat.clock(ms: 999), "0:00", "Expected under a second to read 0:00")
        XCTAssertEqual(TranscriptFormat.clock(ms: -5), "0:00", "Expected a negative time to read 0:00")
        XCTAssertEqual(TranscriptFormat.row(line(12_000, .me, "hello")), "0:12 You: hello")
        XCTAssertEqual(TranscriptFormat.row(line(12_000, .them, "hello")), "0:12 Others: hello")
    }

    func testMergeSortsReplacesAndDropsEmpty() {
        let a = line(1000, .them, "b")
        let b = line(1000, .me, "a")
        let merged = TranscriptFormat.merge([], adding: [a, b])
        XCTAssertEqual(merged.map(\.text), ["a", "b"], "Expected the microphone line first on a tie")
        let replaced = TranscriptFormat.merge(merged, adding: [line(1000, .me, "changed")])
        XCTAssertEqual(replaced.map(\.text), ["changed", "b"], "Expected a line with the same id to replace the old one")
        let dropped = TranscriptFormat.merge(replaced, adding: [line(5000, .me, "   "), line(6000, .me, "")])
        XCTAssertEqual(dropped, replaced, "Expected empty or blank lines to be dropped")
        XCTAssertEqual(TranscriptFormat.merge(dropped, adding: [a, b]), TranscriptFormat.merge(dropped, adding: [a, b]))
    }

    func testMeetingRecordRoundTripAndDuration() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let m = MeetingRecord(id: "x", eventID: "e", title: "T", start: start, end: start.addingTimeInterval(600),
                              invitees: [Invitee(name: "Ann", email: "a@x.com", isOrganizer: true, response: .accepted)],
                              calendarTitle: "Work", service: "zoom",
                              lines: [line(0, .me, "hi", end: 90_000)], isFinal: true, speechNote: .unavailable)
        let data = try JSONEncoder().encode(m)
        XCTAssertEqual(try JSONDecoder().decode(MeetingRecord.self, from: data), m, "Expected the record to survive a JSON round trip")
        XCTAssertEqual(m.durationSeconds, 90, "Expected the length from the last line's end")
        var none = m; none.lines = []
        XCTAssertEqual(none.durationSeconds, 600, "Expected end minus start without lines")
        none.end = start.addingTimeInterval(-10)
        XCTAssertEqual(none.durationSeconds, 0, "Expected 0 when end is before start")
    }

    func testPcmChunkParsing() {
        let floats: [Float] = [0.5, -0.25, 1.0]
        var payload = Data()
        for f in floats { var v = f.bitPattern.littleEndian; withUnsafeBytes(of: &v) { payload.append(contentsOf: $0) } }
        var input = Data("{\"t\":\"pcm\",\"track\":\"them\",\"ms\":250,\"n\":3}\n".utf8)
        input.append(payload)
        var whole = RecorderFrameParser()
        let frames = whole.feed(input)
        XCTAssertEqual(frames, [.pcm(track: .them, startMs: 250, sampleCount: 3)])
        let chunks = whole.takeChunks()
        XCTAssertEqual(chunks, [PcmChunk(track: .them, startMs: 250, samples: floats)], "Expected one chunk with the three samples")
        XCTAssertEqual(whole.takeChunks(), [], "Expected no chunks the second time")
        var bytewise = RecorderFrameParser()
        for b in input { _ = bytewise.feed(Data([b])) }
        XCTAssertEqual(bytewise.takeChunks(), chunks, "Expected the same chunks when fed one byte at a time")
        // samples whose bytes contain 0x0A
        let nl: Float = Float(bitPattern: 0x0A0A0A0A)
        var p2 = Data("{\"t\":\"pcm\",\"track\":\"me\",\"ms\":0,\"n\":1}\n".utf8)
        var v = nl.bitPattern.littleEndian
        withUnsafeBytes(of: &v) { p2.append(contentsOf: $0) }
        var parser = RecorderFrameParser()
        _ = parser.feed(p2)
        XCTAssertEqual(parser.takeChunks().first?.samples.first?.bitPattern, 0x0A0A0A0A, "Expected newline bytes in the payload to be kept")
    }

    func testMeetingsWindowContent() {
        let base = Date(timeIntervalSince1970: 1_000_000)
        func rec(_ id: String, _ off: TimeInterval, lines: [TranscriptLine] = [], final: Bool = false, note: SpeechProblem? = nil) -> MeetingRecord {
            MeetingRecord(id: id, eventID: id, title: "M\(id)", start: base.addingTimeInterval(off), end: base.addingTimeInterval(off + 60),
                          lines: lines, isFinal: final, speechNote: note)
        }
        let empty = MeetingsWindowContent.make(meetings: [], recordingID: nil, selectedID: nil, dateFormatter: { _ in "d" })
        XCTAssertEqual(empty.emptyListText, "No transcribed meetings yet.")
        XCTAssertEqual(empty.detailText, "Select a meeting.")
        let ms = [rec("a", 0), rec("b", 200), rec("c", 100, lines: [line(12_000, .me, "text")], final: true)]
        let c = MeetingsWindowContent.make(meetings: ms, recordingID: "b", selectedID: "c", dateFormatter: { _ in "D" })
        XCTAssertEqual(c.rows.map(\.id), ["b", "c", "a"], "Expected newest first")
        XCTAssertEqual(c.rows.map(\.isRecording), [true, false, false])
        XCTAssertEqual(c.rows.first?.dateLine, "D")
        XCTAssertEqual(c.transcriptRows, ["0:12 You: text"])
        let live = MeetingsWindowContent.make(meetings: [rec("a", 0)], recordingID: "a", selectedID: "a", dateFormatter: { _ in "" })
        XCTAssertEqual(live.detailText, "No transcript lines yet.")
        let done = MeetingsWindowContent.make(meetings: [rec("a", 0, final: true)], recordingID: nil, selectedID: "a", dateFormatter: { _ in "" })
        XCTAssertTrue(done.detailText?.contains("No speech was recognised") == true, "Expected the no-speech text, got \(String(describing: done.detailText))")
        let un = MeetingsWindowContent.make(meetings: [rec("a", 0, final: true, note: .unavailable)], recordingID: nil, selectedID: "a", dateFormatter: { _ in "" })
        XCTAssertEqual(un.detailText, TranscriptFormat.speechMessage(.unavailable))
        XCTAssertEqual(TranscriptFormat.speechMessage(.unavailable),
                       "Speech recognition is not available, so there is no transcript. The audio was deleted.")
    }
}
