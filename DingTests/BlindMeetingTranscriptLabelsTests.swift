import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindMeetingTranscriptLabelsTests: IsolatedDefaultsTestCase {
    private func lines() -> [TranscriptLine] {
        [
            TranscriptLine(startMs: 0, endMs: 1000, track: .me, text: "Hello"),
            TranscriptLine(startMs: 1000, endMs: 3000, track: .them, text: "This is Sam", speakerNumber: 1),
            TranscriptLine(startMs: 3000, endMs: 4000, track: .them, text: "Thanks", speakerNumber: 2),
            TranscriptLine(startMs: 4000, endMs: 5000, track: .me, text: "Right"),
        ]
    }

    private func speakers(invitees: InviteeList) -> [MeetingSpeaker] {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = DingEvent(id: "m1", title: "Sync", start: start, end: start.addingTimeInterval(1800),
                              invitees: invitees)
        let tuples = lines().map { (track: $0.track.rawValue, voice: $0.speakerNumber, text: $0.text) }
        return MeetingVoiceLabels.make(lines: tuples, candidates: event.invitees.candidates).speakers
    }

    func testInviteesNameTheOtherVoices() {
        let list = InviteeList(others: [Invitee(name: "Sam Lee", email: "sam@acme.com"),
                                        Invitee(name: "Riley Okafor", email: "riley@acme.com")])
        let result = speakers(invitees: list)
        XCTAssertEqual(result.map { $0.text }, ["You", "Sam Lee?", "Riley Okafor?", "You"],
                       "Expected You for the microphone lines and guessed invitee names for the two voices")
        XCTAssertEqual(result.map { $0.isGuess }, [false, true, true, false],
                       "Expected only the two guessed names to be marked as guesses")
    }

    func testNoInviteesGivesNumberedSpeakers() {
        let result = speakers(invitees: .empty)
        XCTAssertEqual(result.map { $0.text }, ["You", "Speaker 1", "Speaker 2", "You"],
                       "Expected numbered speakers when the meeting has no invitees")
        XCTAssertEqual(result.map { $0.isGuess }, [false, false, false, false],
                       "Expected no guess marks without invitees")
    }
}
