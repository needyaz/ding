import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindDeleteMeetingTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!
    private var model: AppModel!

    private func meeting(_ id: String, at t: Double) -> MeetingRecord {
        MeetingRecord(
            id: id, eventID: "e-\(id)", title: "Meeting \(id)", start: Date(timeIntervalSince1970: t),
            end: Date(timeIntervalSince1970: t + 600), invitees: [],
            lines: [TranscriptLine(startMs: 0, endMs: 10, track: .me, text: "text of \(id)")], isFinal: true)
    }

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindDeleteMeetingTests-\(UUID().uuidString)")
            model = AppModel.test(meetings: MeetingsModel(store: MeetingStore(root: root)))
            model.meetings.upsert(meeting("a", at: 1000))
            model.meetings.upsert(meeting("b", at: 2000))
            model.meetings.upsert(meeting("c", at: 3000))
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            model = nil
            try? FileManager.default.removeItem(at: root)
        }
        super.tearDown()
    }

    private func rowIDs() -> [String] { model.meetings.content().rows.map(\.id) }

    func testLabelsAreTheOnesTheRequestNames() {
        XCTAssertEqual(MeetingsWindowContent.deleteLabel, "Delete", "the menu item and button should be named Delete")
        XCTAssertEqual(MeetingsWindowContent.deleteConfirmationTitle, "Delete this meeting?", "the confirmation title is wrong")
        XCTAssertEqual(MeetingsWindowContent.cancelLabel, "Cancel", "the cancel button should be named Cancel")
    }

    func testRequestAsksForConfirmationAndDeletesNothing() {
        model.requestDelete(meetingID: "b")
        XCTAssertEqual(model.deleteConfirmationMeetingID, "b", "requesting a delete should open the confirmation for that meeting")
        XCTAssertEqual(rowIDs(), ["c", "b", "a"], "nothing should be deleted before confirming")
        model.requestDelete(meetingID: "nope")
        XCTAssertEqual(model.deleteConfirmationMeetingID, "b", "an unknown id should not change the confirmation")
    }

    func testCancelLeavesMeetingAndTranscript() {
        model.requestDelete(meetingID: "b")
        model.cancelDelete()
        XCTAssertNil(model.deleteConfirmationMeetingID, "cancel should close the confirmation")
        XCTAssertEqual(rowIDs(), ["c", "b", "a"], "cancel should leave all meetings in the list")
        XCTAssertEqual(model.meetings.records.first { $0.id == "b" }?.lines.first?.text, "text of b")
        XCTAssertEqual(MeetingStore(root: root).load().count, 3, "cancel should leave all meetings on disk")
    }

    func testConfirmRemovesOnlyThatMeetingAndItSurvivesRelaunchGone() {
        model.requestDelete(meetingID: "b")
        model.confirmDelete()
        XCTAssertNil(model.deleteConfirmationMeetingID, "confirming should close the confirmation")
        XCTAssertEqual(rowIDs(), ["c", "a"], "only the deleted meeting should leave the list")
        let relaunched = MeetingsModel(store: MeetingStore(root: root))
        XCTAssertEqual(Set(relaunched.records.map(\.id)), ["a", "c"], "the deleted meeting should not come back after a relaunch")
    }

    func testDeletingSelectedMeetingLeavesNoStaleSelection() {
        model.meetings.selectedID = "b"
        model.meetings.delete(meetingID: "b")
        XCTAssertTrue(model.meetings.selectedID == nil || model.meetings.selectedID == "a" || model.meetings.selectedID == "c",
                      "selection should be nothing or another meeting, got \(String(describing: model.meetings.selectedID))")
        XCTAssertNotEqual(model.meetings.selectedID, "b", "the deleted meeting should not stay selected")
        XCTAssertEqual(rowIDs(), ["c", "a"])
    }

    func testDeletingTheLastMeetingShowsTheEmptyText() {
        for id in ["a", "b", "c"] { model.meetings.delete(meetingID: id) }
        let content = model.meetings.content()
        XCTAssertTrue(content.rows.isEmpty, "no rows should remain")
        XCTAssertEqual(content.emptyListText, "No transcribed meetings yet.")
    }

    func testTranscribingRowCannotBeDeleted() {
        let content = MeetingsWindowContent.make(
            meetings: [meeting("a", at: 1000), meeting("b", at: 2000)], recordingID: "b")
        XCTAssertEqual(content.rows.first { $0.id == "b" }?.canDelete, false, "a transcribing meeting's Delete should be disabled")
        XCTAssertEqual(content.rows.first { $0.id == "a" }?.canDelete, true, "a finished meeting's Delete should be enabled")
    }
}
