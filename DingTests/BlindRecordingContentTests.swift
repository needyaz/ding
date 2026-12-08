import XCTest
import DingCore
@testable import Ding

final class BlindRecordingContentTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, startingIn s: TimeInterval, minutes: Int = 30, allDay: Bool = false) -> DingEvent {
        let start = now.addingTimeInterval(s)
        return DingEvent(id: id, title: id, start: start, end: start.addingTimeInterval(Double(minutes) * 60), isAllDay: allDay)
    }

    func testParserDropsPcmPayloadThatLooksLikeJson() {
        var parser = RecorderFrameParser()
        var data = Data("{\"t\":\"pcm\",\"track\":\"me\",\"ms\":40,\"n\":3}\n".utf8)
        data.append(Data([0x0A, 0x7B, 0x22, 0x74, 0x22, 0x3A, 0x22, 0x6C, 0x65, 0x76, 0x65, 0x6C]))
        data.append(Data("\n".utf8).prefix(0))
        let frames = parser.feed(data)
        XCTAssertEqual(frames, [.pcm(track: .me, startMs: 40, sampleCount: 3)],
                       "Expected only the pcm frame, but got \(frames)")
        let next = parser.feed(Data("{\"t\":\"warn\",\"code\":\"no-system-audio\"}\n".utf8))
        XCTAssertEqual(next, [.warning(.noSystemAudio)], "Expected a warning frame after the payload, but got \(next)")
    }

    func testParserOneByteAtATimeEqualsOnePiece() {
        let text = Data("{\"t\":\"level\",\"me\":0.5,\"them\":0.25}\nnot json\n{\"t\":\"mic\",\"uid\":null,\"name\":null}\n".utf8)
        var whole = RecorderFrameParser()
        let a = whole.feed(text)
        var bytes = RecorderFrameParser()
        var b: [RecorderFrame] = []
        for byte in text { b += bytes.feed(Data([byte])) }
        XCTAssertEqual(a, b, "Expected the same frames fed whole or byte by byte")
        XCTAssertEqual(a, [.level(me: 0.5, them: 0.25), .other(type: "invalid"), .mic(uid: nil, name: nil)],
                       "Expected level, invalid and mic frames, but got \(a)")
    }

    func testAvailabilityAndMessages() {
        let old = OperatingSystemVersion(majorVersion: 14, minorVersion: 3, patchVersion: 9)
        let ok = OperatingSystemVersion(majorVersion: 14, minorVersion: 4, patchVersion: 0)
        XCTAssertEqual(RecorderAvailability.check(osVersion: old, isAppleSilicon: true), .needsNewerMacOS)
        XCTAssertEqual(RecorderAvailability.check(osVersion: ok, isAppleSilicon: true), .available)
        XCTAssertEqual(RecorderAvailability.check(osVersion: ok, isAppleSilicon: false), .needsAppleSilicon)
        XCTAssertEqual(RecorderAvailability.needsNewerMacOS.message, "Meeting notes need macOS 14.4 or later.")
        XCTAssertEqual(RecorderAvailability.needsAppleSilicon.message, "Meeting notes need a Mac with Apple silicon.")
        XCTAssertNil(RecorderAvailability.available.message)
    }

    func testFolderNamesAndUnusedFolders() throws {
        XCTAssertEqual(MeetingFiles.folderName(forEventID: "AB12:cd@1800000000"), "AB12_cd_1800000000")
        XCTAssertEqual(MeetingFiles.folderName(forEventID: ""), "meeting")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MeetingFiles.make(root: root, eventID: "e1")
        XCTAssertEqual(first.directory.lastPathComponent, "e1")
        try FileManager.default.createDirectory(at: first.directory, withIntermediateDirectories: true)
        XCTAssertEqual(MeetingFiles.unused(root: root, eventID: "e1").directory.lastPathComponent, "e1-2")
    }

    func testRecordingTargetPicking() {
        XCTAssertEqual(RecordingTarget.pick(events: [event("soon", startingIn: 300), event("on", startingIn: -600)], now: now)?.id, "on")
        XCTAssertEqual(RecordingTarget.pick(events: [event("a", startingIn: -1200), event("b", startingIn: -300)], now: now)?.id, "b")
        XCTAssertNil(RecordingTarget.pick(events: [event("far", startingIn: 16 * 60)], now: now))
        XCTAssertNil(RecordingTarget.pick(events: [event("day", startingIn: -60, minutes: 1440, allDay: true)], now: now))
        XCTAssertNil(RecordingTarget.pick(events: [], now: now))
    }

    func testControlContentForPhases() {
        let target = event("Standup", startingIn: -60)
        func make(_ phase: RecorderPhase, _ w: Set<RecorderWarning> = [], target t: DingEvent? = target) -> RecordingControlContent {
            RecordingControlContent.make(availability: .available, target: t, phase: phase, warnings: w, now: now)
        }
        let idle = make(.idle)
        XCTAssertEqual(idle.action, .record)
        XCTAssertEqual(idle.buttonTitle, "Transcribe this meeting")
        XCTAssertEqual(idle.caption, "Standup")
        XCTAssertEqual(make(.idle, target: nil).caption, "Transcribing is available while a meeting is on.")
        XCTAssertEqual(make(.starting).caption, "Starting to transcribe…")
        let rec = make(.recording(since: now.addingTimeInterval(-5)))
        XCTAssertEqual(rec.action, .stop)
        XCTAssertEqual(rec.buttonTitle, "Stop transcribing")
        XCTAssertEqual(rec.caption, "Transcribing 0:05")
        XCTAssertEqual(make(.recording(since: now.addingTimeInterval(-3723))).caption, "Transcribing 1:02:03")
        XCTAssertEqual(make(.recording(since: now.addingTimeInterval(-5)), [.noSystemAudio]).caption,
                       "Transcribing 0:05 · The call's sound is not being captured")
        XCTAssertEqual(make(.recording(since: now.addingTimeInterval(-5)), [.micRefused]).caption,
                       "Transcribing 0:05 · Ding may not use the microphone")
        XCTAssertEqual(make(.stopping).caption, "Finishing…")
        XCTAssertEqual(make(.failed(.couldNotStart)).caption, "Ding could not start transcribing.")
        XCTAssertEqual(make(.failed(.microphoneDenied)).caption, "Allow Ding to use the microphone in System Settings, then try again.")
        XCTAssertEqual(make(.failed(.endedUnexpectedly)).caption, "Transcribing stopped unexpectedly. Its audio was deleted.")
        XCTAssertEqual(make(.failed(.couldNotStart), target: nil).action, .none)
    }
}
