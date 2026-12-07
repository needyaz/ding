import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindMeetingTranscriptLabelsTests: IsolatedDefaultsTestCase {
    private func lines(_ items: [(RecorderTrack, Int?, String)]) -> [TranscriptLine] {
        items.enumerated().map { i, item in
            TranscriptLine(startMs: i * 1000, endMs: i * 1000 + 500, track: item.0, text: item.2, speakerNumber: item.1)
        }
    }

    private func shown(invitees: [Invitee], lines: [TranscriptLine]) -> MeetingsWindowContent {
        let calendar = FakeCalendar()
        calendar.access = .granted
        let model = AppModel.test(calendar: calendar)
        let record = MeetingRecord(id: "m1", eventID: "e1", title: "Sync", start: Date(timeIntervalSince1970: 1000),
                                   end: Date(timeIntervalSince1970: 2000), invitees: invitees, lines: lines, isFinal: true)
        model.meetings.upsert(record, persist: false)
        model.meetings.selectedID = "m1"
        return model.meetings.content(dateFormatter: { _ in "" })
    }

    private let people = [Invitee(name: "Sam Lee", email: "sam@example.com"),
                          Invitee(name: "Riley Okafor", email: "riley@example.com")]

    func testOtherVoicesAreNamedFromTheInviteeList() {
        let ls = lines([(.me, nil, "Hello"), (.them, 1, "This is Sam"), (.them, 2, "Thanks")])
        let content = shown(invitees: people, lines: ls)
        let speakers = MeetingVoiceLabels.make(lines: ls.map { ($0.track.rawValue, $0.speakerNumber, $0.text) },
                                               candidates: people).speakers
        XCTAssertEqual(speakers.map(\.text), ["You", "Sam Lee?", "Riley Okafor?"], "Expected You and two guessed names")
        XCTAssertEqual(speakers.map(\.isGuess), [false, true, true], "Expected only the two names to be guesses")
        XCTAssertEqual(content.transcriptRows.map { $0.split(separator: " ", maxSplits: 1).last.map(String.init) ?? "" },
                       ["You: Hello", "Sam Lee?: This is Sam", "Riley Okafor?: Thanks"],
                       "Expected the Meetings window rows to carry the labels")
    }

    func testMeetingWithoutInviteesUsesSpeakerNumbers() {
        let ls = lines([(.me, nil, "Hello"), (.them, 1, "Yes"), (.them, 2, "Thanks")])
        let content = shown(invitees: [], lines: ls)
        let speakers = MeetingVoiceLabels.make(lines: ls.map { ($0.track.rawValue, $0.speakerNumber, $0.text) },
                                               candidates: []).speakers
        XCTAssertEqual(speakers.map(\.text), ["You", "Speaker 1", "Speaker 2"])
        XCTAssertEqual(speakers.map(\.isGuess), [false, false, false])
        XCTAssertEqual(content.transcriptRows.count, 3)
    }

    func testSelfIntroductionLabelsAVoiceEvenWithNoInvitees() {
        let ls = [TranscriptLine(startMs: 0, endMs: 500, track: .them, text: "I'm Sam", speakerNumber: 1),
                  TranscriptLine(startMs: 1000, endMs: 1500, track: .them, text: "Hi", speakerNumber: 2)]
        let content = shown(invitees: [], lines: ls)
        XCTAssertEqual(content.transcriptRows, ["0:00 Sam?: I'm Sam", "0:01 Speaker 2: Hi"],
                       "Expected the window's rows to show the introduced name as a guess and the other voice by number")
    }
}
