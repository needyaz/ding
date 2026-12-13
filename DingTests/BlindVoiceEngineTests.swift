import XCTest
import AVFoundation
import DingCore

/// Serves the part of a line's recording that matches the asked times.
private final class RecordingAudio: ThemAudioSource {
    struct Clip { let startMs: Int; let samples: [Float] }
    var clips: [Clip] = []

    func samples(startMs: Int, endMs: Int) -> [Float]? {
        guard let clip = clips.last(where: { $0.startMs <= startMs }) else { return nil }
        let from = max(0, (startMs - clip.startMs) * 16)
        let to = min(clip.samples.count, (endMs - clip.startMs) * 16)
        guard from < to else { return nil }
        return Array(clip.samples[from..<to])
    }
}

@MainActor
final class BlindVoiceEngineTests: IsolatedDefaultsTestCase {
    private func load(_ name: String) throws -> [Float] {
        guard let url = Bundle(for: Self.self).url(forResource: name, withExtension: "flac", subdirectory: "Voices") else {
            XCTFail("Expected the recording \(name).flac in the test bundle under Voices, but it is missing")
            throw CocoaError(.fileNoSuchFile)
        }
        let file = try AVAudioFile(forReading: url)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        let frames = AVAudioFrameCount(file.length)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)!
        try file.read(into: buffer)
        XCTAssertEqual(file.processingFormat.sampleRate, format.sampleRate, "Expected \(name) to be 16 kHz")
        guard let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    func testRealModelMakesStableVoicePrintsThatSeparateTwoPeople() throws {
        let a0 = try load("1272-128104-0000")
        let a6 = try load("1272-128104-0006")
        let b6 = try load("1462-170138-0006")
        let embedder = SherpaVoiceEmbedder(bundle: BuiltApp.bundle ?? .main)
        let first = try embedder.embed(samples: a0)
        XCTAssertEqual(first.values.count, 192, "Expected a voice print of 192 values, got \(first.values.count)")
        let again = try embedder.embed(samples: a0)
        XCTAssertGreaterThan(first.cosine(to: again), 0.99, "Expected two prints of the same recording to be nearly identical")
        let same = first.cosine(to: try embedder.embed(samples: a6))
        let other0 = first.cosine(to: try embedder.embed(samples: b6))
        let other6 = try embedder.embed(samples: a6).cosine(to: try embedder.embed(samples: b6))
        XCTAssertGreaterThan(same, other0, "Expected same-person similarity \(same) above different-person \(other0)")
        XCTAssertGreaterThan(same, other6, "Expected same-person similarity \(same) above different-person \(other6)")
    }

    private func meeting() throws -> (FakeVoiceStore, RecordingAudio, [VoiceLine]) {
        let names = ["1272-128104-0000", "1462-170138-0006", "1272-128104-0006", "1462-170138-0007",
                     "1272-128104-0008", "1462-170138-0008", "1272-128104-0010", "1272-128104-0012"]
        let lengths = [5855, 8580, 5640, 5255, 5120, 6320, 5600, 5380]
        let store = FakeVoiceStore()
        let audio = RecordingAudio()
        var lines: [VoiceLine] = []
        for (n, name) in names.enumerated() {
            let start = n * 10_000
            let line = TranscriptLine(startMs: start, endMs: start + lengths[n], track: .them, text: name)
            store.lines.append(line)
            lines.append(VoiceLine(id: line.id, startMs: line.startMs, endMs: line.endMs))
            audio.clips.append(.init(startMs: start, samples: try load(name)))
        }
        store.lines.append(TranscriptLine(startMs: 3000, endMs: 5000, track: .me, text: "mine one"))
        store.lines.append(TranscriptLine(startMs: 43_000, endMs: 46_000, track: .me, text: "mine two"))
        return (store, audio, lines)
    }

    func testThreeVoiceMeetingGivesTwoSpeakersNumberedByTalkTime() async throws {
        let (store, audio, lines) = try meeting()
        let voices = MeetingVoices(embedder: { SherpaVoiceEmbedder(bundle: BuiltApp.bundle ?? .main) }, audio: audio, isEnabled: { true }, store: store)
        for line in lines { voices.lineFinalized(line) }
        await voices.meetingEnded()
        let finished: VoiceStatus = voices.status
        XCTAssertTrue(finished == VoiceStatus.idle, "Expected the work to end idle, got \(finished)")
        let them = store.lines.filter { $0.track == .them }
        let numbers = them.map(\.speakerNumber)
        XCTAssertEqual(numbers, [1, 2, 1, 2, 1, 2, 1, 1],
                       "Expected the 1272 lines to be Speaker 1 and the 1462 lines Speaker 2, got \(numbers)")
        XCTAssertTrue(store.lines.filter { $0.track == .me }.allSatisfy { $0.speakerNumber == nil },
                      "Expected the me lines to have no speaker number")
    }

    func testThreeVoiceMeetingWithTheSettingOffLeavesLinesUnnumbered() async throws {
        let (store, audio, lines) = try meeting()
        let voices = MeetingVoices(embedder: { SherpaVoiceEmbedder(bundle: BuiltApp.bundle ?? .main) }, audio: audio, isEnabled: { false }, store: store)
        for line in lines { voices.lineFinalized(line) }
        await voices.meetingEnded()
        XCTAssertTrue(store.lines.allSatisfy { $0.speakerNumber == nil },
                      "Expected no speaker numbers when Tell voices apart is off")
    }
}
