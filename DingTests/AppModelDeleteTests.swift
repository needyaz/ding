import XCTest
import DingCore
@testable import Ding

@MainActor
final class AppModelDeleteTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var root: URL!
    private var model: AppModel!

    private func record(_ id: String, start: Double) -> MeetingRecord {
        MeetingRecord(id: id, eventID: "e", title: id, start: Date(timeIntervalSince1970: start),
                      end: Date(timeIntervalSince1970: start + 100),
                      lines: [TranscriptLine(startMs: 0, endMs: 10, track: .me, text: "hello")], isFinal: true)
    }

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelDeleteTests-\(UUID().uuidString)")
            model = AppModel.test(meetings: MeetingsModel(store: MeetingStore(root: root)))
            model.meetings.upsert(record("a", start: 1000))
            model.meetings.upsert(record("b", start: 2000))
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            model = nil
            try? FileManager.default.removeItem(at: root)
        }
        super.tearDown()
    }

    func testRequestAsksAndDeletesNothing() {
        model.requestDelete(meetingID: "a")
        XCTAssertEqual(model.deleteConfirmationMeetingID, "a")
        XCTAssertEqual(model.meetings.records.count, 2)
    }

    func testUnknownMeetingIsNotAsked() {
        model.requestDelete(meetingID: "zzz")
        XCTAssertNil(model.deleteConfirmationMeetingID)
    }

    func testCancelChangesNothing() {
        model.requestDelete(meetingID: "a")
        model.cancelDelete()
        XCTAssertNil(model.deleteConfirmationMeetingID)
        XCTAssertEqual(model.meetings.records.map(\.id), ["b", "a"])
        XCTAssertEqual(model.meetings.records.last?.lines.count, 1)
    }

    func testConfirmRemovesMeetingAndItStaysGoneAfterRelaunch() {
        model.meetings.selectedID = "a"
        model.requestDelete(meetingID: "a")
        model.confirmDelete()
        XCTAssertNil(model.deleteConfirmationMeetingID)
        XCTAssertEqual(model.meetings.content().rows.map(\.id), ["b"])
        XCTAssertNotEqual(model.meetings.selectedID, "a")
        XCTAssertEqual(MeetingsModel(store: MeetingStore(root: root)).records.map(\.id), ["b"])
    }

    func testConfirmWithoutRequestDoesNothing() {
        model.confirmDelete()
        XCTAssertEqual(model.meetings.records.count, 2)
    }

    func testDeletingTheLastMeetingShowsTheEmptyText() {
        for id in ["a", "b"] {
            model.requestDelete(meetingID: id)
            model.confirmDelete()
        }
        XCTAssertEqual(model.meetings.content().emptyListText, "No transcribed meetings yet.")
    }

    func testRowsOfFinishedMeetingsCanBeDeletedButNotTheOneTranscribing() {
        let rows = model.meetings.content(recordingID: "a").rows
        XCTAssertEqual(rows.first { $0.id == "a" }?.canDelete, false)
        XCTAssertEqual(rows.first { $0.id == "b" }?.canDelete, true)
    }
}
