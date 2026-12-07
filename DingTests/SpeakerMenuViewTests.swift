import XCTest
import SwiftUI
import DingCore
@testable import Ding

@MainActor
final class SpeakerMenuViewTests: IsolatedDefaultsTestCase {
    func testBuildsForGuessAndAnonymousVoicesAndYouHasNoMenu() {
        let model = AppModel.test()
        var lines = [TranscriptLine(startMs: 0, endMs: 1, track: .them, text: "hi, I'm Sam", speakerNumber: 1),
                     TranscriptLine(startMs: 2, endMs: 3, track: .them, text: "ok", speakerNumber: 2)]
        lines[0].speakerID = "1"
        model.meetings.upsert(MeetingRecord(id: "m", eventID: "e", title: "T", start: Date(), end: Date(),
                                            lines: lines, isFinal: true), persist: false)
        for id in ["1", "2"] {
            let host = NSHostingView(rootView: SpeakerMenu(model: model, meetingID: "m", speakerID: id, lineIndex: 0))
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.width, 0)
        }
        XCTAssertFalse(SpeakerMenu.hasMenu(for: .voice(id: "me", isMe: true)))
        XCTAssertTrue(SpeakerMenu.hasMenu(for: .voice(id: "1", name: "Sam", isGuess: true)))
    }
}
