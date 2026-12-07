import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindMeetingTranscriptLabelsTests: IsolatedDefaultsTestCase {
    private let sam = Invitee(name: "Sam Lee", email: "sam@example.com")
    private let riley = Invitee(name: "Riley Okafor", email: "riley@example.com")

    private func lines() -> [TranscriptLine] {
        [TranscriptLine(startMs: 0, endMs: 500, track: .me, text: "Hello everyone", speakerNumber: nil),
         TranscriptLine(startMs: 1000, endMs: 1500, track: .them, text: "This is Sam", speakerNumber: 1),
         TranscriptLine(startMs: 2000, endMs: 2500, track: .them, text: "Thanks for having us", speakerNumber: 2),
         TranscriptLine(startMs: 3000, endMs: 3500, track: .me, text: "Let's start", speakerNumber: nil)]
    }

    private func model(with record: MeetingRecord) -> AppModel {
        let calendar = FakeCalendar()
        calendar.access = .granted
        let model = AppModel.test(calendar: calendar, speech: FakeSpeechTranscriber())
        model.meetings.upsert(record, persist: false)
        model.meetings.selectedID = record.id
        return model
    }

    private func record(invitees: [Invitee], lines: [TranscriptLine]) -> MeetingRecord {
        MeetingRecord(id: "m1", eventID: "e1", title: "Sync", start: Date(timeIntervalSince1970: 1000),
                      end: Date(timeIntervalSince1970: 2000), invitees: invitees, lines: lines, isFinal: true)
    }

    func testMeetingsWindowShowsLabelsOnEachLine() {
        let model = model(with: record(invitees: [sam, riley], lines: lines()))
        let rows = model.meetings.content().transcriptRows
        XCTAssertEqual(rows, ["0:00 You: Hello everyone", "0:01 Sam Lee?: This is Sam",
                              "0:02 Riley Okafor?: Thanks for having us", "0:03 You: Let's start"],
                       "Expected the Meetings window transcript rows to show You, Sam Lee? and Riley Okafor?, got \(rows)")
    }

    func testMeetingsWindowWithoutInviteesUsesSpeakerNumbers() {
        let ls = [TranscriptLine(startMs: 0, endMs: 500, track: .them, text: "I'm Sam", speakerNumber: 1),
                  TranscriptLine(startMs: 1000, endMs: 1500, track: .them, text: "Hi", speakerNumber: 2)]
        let model = model(with: record(invitees: [], lines: ls))
        let rows = model.meetings.content().transcriptRows
        XCTAssertEqual(rows, ["0:00 Sam?: I'm Sam", "0:01 Speaker 2: Hi"],
                       "Expected a self-introduction shown as Sam? and the other voice as Speaker 2 with no invitees, got \(rows)")
    }
}
