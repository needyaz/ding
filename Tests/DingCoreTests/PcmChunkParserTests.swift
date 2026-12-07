import XCTest
@testable import DingCore

/// The sound after each `pcm` line, handed out as chunks.
final class PcmChunkParserTests: DingCoreTestCase {
    // The second sample is made of newline bytes, which must not split the payload.
    private let samples: [Float] = [0.5, Float(bitPattern: 0x0A0A_0A0A), -2.25]

    private var input: Data {
        var data = Data(#"{"t":"pcm","track":"them","ms":1500,"n":3}"#.utf8) + Data([0x0A])
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            data.append(Data(bytes: &bits, count: 4))
        }
        return data
    }

    func testOneChunkWithTheSamples() {
        var parser = RecorderFrameParser()
        XCTAssertEqual(parser.feed(input), [.pcm(track: .them, startMs: 1500, sampleCount: 3)])
        XCTAssertEqual(parser.takeChunks(), [PcmChunk(track: .them, startMs: 1500, samples: samples)])
        XCTAssertEqual(parser.takeChunks(), [])
    }

    func testByteByByteGivesTheSameChunks() {
        var whole = RecorderFrameParser()
        _ = whole.feed(input)
        var pieces = RecorderFrameParser()
        for byte in input { _ = pieces.feed(Data([byte])) }
        XCTAssertEqual(pieces.takeChunks(), whole.takeChunks())
    }

    func testSampleRate() {
        XCTAssertEqual(RecorderFrameParser.sampleRate, 16000)
    }
}
