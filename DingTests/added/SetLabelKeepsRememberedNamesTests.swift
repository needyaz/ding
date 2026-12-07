import XCTest
import DingCore
@testable import Ding

/// Naming a voice in a later meeting relabels the same voice in an earlier meeting without stored speakers, and that
/// meeting keeps the names the voice memory gives its other voices.
@MainActor
final class SetLabelKeepsRememberedNamesTests: IsolatedDefaultsTestCase {
    func testRelabellingAnEarlierMeetingKeepsTheRememberedNameOfAnotherVoice() {
        let recent = Date()
        let store = InMemoryVoiceStore()
        store.library.rememberNamed(name: "Pat", print: VoicePrint(values: [0, 1]), lineCount: 2, meetingID: "old",
                                    meetingEnd: recent, sample: nil)
        store.library.rememberUnknown(print: VoicePrint(values: [1, 0]), lineCount: 2, meetingID: "A",
                                      meetingEnd: recent, sample: nil)
        store.library.rememberUnknown(print: VoicePrint(values: [1, 0]), lineCount: 2, meetingID: "B",
                                      meetingEnd: recent, sample: nil)
        Preferences().rememberUnknownVoices = true
        let meetings = MeetingsModel(store: MeetingStore(root: nil))
        let memory = VoiceMemoryService(store: store, access: meetings, preferences: Preferences())
        let model = AppModel.test(meetings: meetings, voiceMemory: memory)
        meetings.upsert(MeetingRecord(
            id: "A", eventID: "A", title: "A", start: recent.addingTimeInterval(-7200), end: recent.addingTimeInterval(-3600),
            lines: [TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "hello", speakerNumber: 1,
                                   prints: [VoicePrint(values: [1, 0])]),
                    TranscriptLine(startMs: 3000, endMs: 6000, track: .them, text: "hi there", speakerNumber: 2,
                                   prints: [VoicePrint(values: [0, 1])])],
            isFinal: true), persist: false)
        meetings.upsert(MeetingRecord(
            id: "B", eventID: "B", title: "B", start: recent.addingTimeInterval(-600), end: recent,
            lines: [TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "hello", speakerNumber: 1,
                                   prints: [VoicePrint(values: [1, 0])])],
            isFinal: true), persist: false)

        model.nameSpeaker("1", as: "Sam", meetingID: "B")

        let labels = model.speakers(meetingID: "A").map(\.label)
        XCTAssertEqual(labels, ["Sam", "Pat"])
    }
}
