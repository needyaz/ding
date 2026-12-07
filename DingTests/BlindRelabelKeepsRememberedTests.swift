import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindRelabelKeepsRememberedTests: IsolatedDefaultsTestCase {
    func testRelabelKeepsRememberedName() {
        let prefs = Preferences()
        prefs.rememberUnknownVoices = true
        prefs.rememberNamedVoices = true

        let end = Date()
        let pat = VoicePrint(values: [1, 0, 0])
        let other = VoicePrint(values: [0, 1, 0])
        var library = VoiceLibrary()
        library.rememberNamed(name: "Pat", print: pat, lineCount: 5, meetingID: "Z", meetingEnd: end, sample: nil)
        library.rememberUnknown(print: other, lineCount: 3, meetingID: "A", meetingEnd: end, sample: nil)
        library.rememberUnknown(print: other, lineCount: 1, meetingID: "B", meetingEnd: end, sample: nil)
        let store = InMemoryVoiceStore()
        store.library = library

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DingTests-\(UUID().uuidString)", isDirectory: true)
        let meetings = MeetingsModel(store: MeetingStore(root: root))
        let service = VoiceMemoryService(store: store, access: meetings, preferences: prefs)

        meetings.upsert(MeetingRecord(
            id: "A", eventID: "ea", title: "Earlier", start: end.addingTimeInterval(-7200), end: end.addingTimeInterval(-3600),
            lines: [
                TranscriptLine(startMs: 0, endMs: 1000, track: .them, text: "one", speakerNumber: 1, prints: [pat]),
                TranscriptLine(startMs: 1000, endMs: 2000, track: .them, text: "two", speakerNumber: 2, prints: [other]),
            ], isFinal: true))
        meetings.upsert(MeetingRecord(
            id: "B", eventID: "eb", title: "Later", start: end.addingTimeInterval(-1800), end: end.addingTimeInterval(-900),
            lines: [
                TranscriptLine(startMs: 0, endMs: 1000, track: .them, text: "hello", speakerNumber: 1, prints: [other]),
            ], isFinal: true))

        let model = AppModel.test(meetings: meetings, voiceMemory: service)
        model.nameSpeaker("1", as: "Sam", meetingID: "B")

        let speakers = model.speakers(meetingID: "A")
        let first = speakers.first { $0.id == "1" }
        let second = speakers.first { $0.id == "2" }
        XCTAssertEqual(second?.label, "Sam", "the unknown voice of the earlier meeting should now read Sam, but it reads \(String(describing: second?.label))")
        XCTAssertTrue(["Pat", "Pat?"].contains(first?.label ?? ""),
                      "the other voice of the earlier meeting should still read Pat from the remembered voice, but it reads \(String(describing: first?.label))")
    }
}
