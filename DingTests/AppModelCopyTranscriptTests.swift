import XCTest
import DingCore
@testable import Ding

@MainActor
final class AppModelCopyTranscriptTests: IsolatedDefaultsTestCase {
    private func model(lines: [TranscriptLine], speakers: [MeetingSpeaker]? = nil) -> AppModel {
        let model = AppModel.test()
        model.meetings.upsert(MeetingRecord(
            id: "m", eventID: "e", title: "Sync", start: Date(timeIntervalSince1970: 1000),
            end: Date(timeIntervalSince1970: 2000), lines: lines, isFinal: true, speakers: speakers), persist: false)
        return model
    }

    private let lines = [
        TranscriptLine(startMs: 12_000, endMs: 14_000, track: .me, text: "hello"),
        TranscriptLine(startMs: 20_000, endMs: 22_000, track: .them, text: "hi there", speakerID: "v1"),
    ]

    func testCopiesOneLinePerTranscriptLineWithGuessMarked() {
        let model = model(lines: lines, speakers: [.voice(id: "v1", name: "Sam", number: 1, isGuess: true)])
        model.meetings.selectedID = "m"
        var copied: [String] = []
        model.copyTranscript { copied.append($0) }
        XCTAssertEqual(copied, ["0:12 You: hello\n0:20 Sam?: hi there"])
    }

    func testRenamedSpeakerShowsNewName() {
        let model = model(lines: lines, speakers: [.voice(id: "v1", name: "Sam", number: 1, isGuess: true)])
        model.meetings.selectedID = "m"
        model.nameSpeaker("v1", as: "Alex", meetingID: "m")
        XCTAssertEqual(model.selectedTranscriptText, "0:12 You: hello\n0:20 Alex: hi there")
    }

    func testNothingToCopyWithoutSelectionOrLines() {
        let model = model(lines: [])
        var calls = 0
        model.copyTranscript { _ in calls += 1 }
        model.meetings.selectedID = "m"
        model.copyTranscript { _ in calls += 1 }
        model.meetings.selectedID = "missing"
        model.copyTranscript { _ in calls += 1 }
        XCTAssertNil(model.selectedTranscriptText)
        XCTAssertEqual(calls, 0)
    }

    func testUnstoredSpeakersUseTheNamesTheWindowMenuShows() {
        let model = model(lines: lines)
        model.meetings.selectedID = "m"
        let label = model.speakers(meetingID: "m").first { $0.id == "v1" }?.label ?? "?"
        XCTAssertEqual(model.selectedTranscriptText, "0:12 You: hello\n0:20 \(label): hi there")
    }
}
