import XCTest
import DingCore
@testable import Ding

@MainActor
final class MeetingTranscriptSpeakersTests: IsolatedDefaultsTestCase {
    private func record(invitees: [Invitee]) -> MeetingRecord {
        MeetingRecord(id: "m", eventID: "e", title: "Sync", start: Date(timeIntervalSince1970: 0),
                      end: Date(timeIntervalSince1970: 1800), invitees: invitees,
                      lines: [TranscriptLine(startMs: 0, endMs: 1000, track: .me, text: "Hello"),
                              TranscriptLine(startMs: 2000, endMs: 3000, track: .them, text: "This is Sam", speakerNumber: 1),
                              TranscriptLine(startMs: 4000, endMs: 5000, track: .them, text: "Thanks", speakerNumber: 2)],
                      isFinal: true)
    }

    func testTranscriptShowsNamesFromInvitees() {
        let invitees = [Invitee(name: "Sam Lee", email: "s@x.com"), Invitee(name: "Riley Okafor", email: "r@x.com"),
                        Invitee(name: "Gone", email: "g@x.com", response: .declined)]
        let content = MeetingsWindowContent.make(meetings: [record(invitees: invitees)], selectedID: "m")
        XCTAssertEqual(content.transcriptLines.map(\.speaker), [
            MeetingSpeaker(text: "You", isGuess: false), MeetingSpeaker(text: "Sam Lee?", isGuess: true),
            MeetingSpeaker(text: "Riley Okafor?", isGuess: true)])
        XCTAssertEqual(content.transcriptLines[1].clock, "0:02")
    }

    func testTranscriptWithoutInviteesNumbersVoices() {
        let content = MeetingsWindowContent.make(meetings: [record(invitees: [])], selectedID: "m")
        XCTAssertEqual(content.transcriptLines.map(\.speaker.text), ["You", "Sam?", "Speaker 2"])
    }
}
