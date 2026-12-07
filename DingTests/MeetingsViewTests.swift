import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// Builds the Meetings window and the menu's button without opening a window or touching speech recognition.
@MainActor
final class MeetingsViewTests: IsolatedDefaultsTestCase {
    private func render<V: View>(_ view: V, file: StaticString = #filePath, line: UInt = #line) {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0, file: file, line: line)
    }

    private func meeting(_ id: String, at seconds: TimeInterval, isFinal: Bool = true) -> MeetingRecord {
        MeetingRecord(id: id, eventID: id, title: "Meeting \(id)", start: Date(timeIntervalSince1970: seconds),
                      end: Date(timeIntervalSince1970: seconds + 600),
                      lines: [TranscriptLine(startMs: 12_000, endMs: 14_000, track: .me, text: "hello")], isFinal: isFinal)
    }

    func testBuildsWithNoMeetings() {
        render(MeetingsView(model: .test()))
    }

    func testBuildsWithMeetings() throws {
        let model = AppModel.test()
        model.meetings.upsert(meeting("a", at: 0))
        model.meetings.upsert(meeting("b", at: 1000))
        model.meetings.selectedID = "b"
        XCTAssertEqual(model.meetings.records.map(\.id), ["b", "a"])
        render(MeetingsView(model: model))
    }

    func testBuildsWithARecordingInProgress() {
        let model = AppModel.test()
        model.meetings.upsert(meeting("live", at: 0, isFinal: false))
        render(MeetingsView(model: model))
    }

    func testMenuWithTheMeetingsButtonBuilds() {
        render(MeetingsButton())
        let model = AppModel.test()
        model.access = .granted
        render(MenuContentView(model: model))
    }
}
