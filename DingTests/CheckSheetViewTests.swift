import XCTest
import SwiftUI
import DingCore
@testable import Ding

@MainActor
final class CheckSheetViewTests: IsolatedDefaultsTestCase {
    func testBuildsForAMeetingWithUnsureVoices() {
        let model = AppModel.test()
        let lines = [TranscriptLine(startMs: 0, endMs: 1, track: .them, text: "hi, I'm Sam", speakerNumber: 1),
                     TranscriptLine(startMs: 2, endMs: 3, track: .them, text: "ok", speakerNumber: 2)]
        model.meetings.upsert(MeetingRecord(id: "m", eventID: "e", title: "T", start: Date(), end: Date(),
                                            lines: lines, isFinal: true), persist: false)
        XCTAssertEqual(CheckNotice.rows(speakers: model.speakers(meetingID: "m"), lines: lines).map(\.label),
                       ["Sam?", "Speaker 2"])
        let host = NSHostingView(rootView: CheckSheet(model: model, meetingID: "m"))
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }
}
