import XCTest
@testable import DingCore

final class RecorderParsingTests: DingCoreTestCase {
    private func parse(_ text: String) -> [RecorderFrame] {
        var parser = RecorderFrameParser()
        return parser.feed(Data(text.utf8))
    }

    func testProtocolLines() {
        XCTAssertEqual(parse("{\"t\":\"level\",\"me\":0.5,\"them\":0.25}\n"), [.level(me: 0.5, them: 0.25)])
        XCTAssertEqual(parse("{\"t\":\"warn\",\"code\":\"no-system-audio\"}\n"), [.warning(.noSystemAudio)])
        XCTAssertEqual(parse("{\"t\":\"warn\",\"code\":\"weird\"}\n"), [.warning(.other("weird"))])
        XCTAssertEqual(parse("{\"t\":\"mic\",\"uid\":null,\"name\":null}\n"), [.mic(uid: nil, name: nil)])
        XCTAssertEqual(parse("{\"t\":\"speech\"}\n"), [.other(type: "speech")])
        XCTAssertEqual(parse("not json\n"), [.other(type: "invalid")])
    }

    func testPcmPayloadIsSkippedEvenWhenItLooksLikeLines() {
        var bytes = Data("{\"t\":\"pcm\",\"track\":\"me\",\"ms\":40,\"n\":3}\n".utf8)
        bytes.append(Data([0x0A]) + Data("{\"t\":\"level\"}".utf8) .prefix(11))
        bytes.append(Data("{\"t\":\"level\",\"me\":1,\"them\":0}\n".utf8))
        var whole = RecorderFrameParser()
        XCTAssertEqual(whole.feed(bytes), [.pcm(track: .me, startMs: 40, sampleCount: 3), .level(me: 1, them: 0)])
        var single = RecorderFrameParser()
        var frames: [RecorderFrame] = []
        for byte in bytes { frames += single.feed(Data([byte])) }
        XCTAssertEqual(frames, [.pcm(track: .me, startMs: 40, sampleCount: 3), .level(me: 1, them: 0)])
    }

    func testHalfLineWaits() {
        var parser = RecorderFrameParser()
        XCTAssertEqual(parser.feed(Data("{\"t\":\"warn\",".utf8)), [])
        XCTAssertEqual(parser.feed(Data("\"code\":\"no-mic\"}\n{\"t\":\"warn\",\"code\":\"mic-gone\"}\n".utf8)), [.warning(.noMic), .warning(.micGone)])
    }
}
