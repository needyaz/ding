import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindDefaultMeetingsRootTests: IsolatedDefaultsTestCase {
    nonisolated(unsafe) private var madeIDs: [String] = []

    override func tearDown() {
        MainActor.assumeIsolated {
            if let root = MeetingRecorder.defaultRoot() {
                for id in madeIDs {
                    try? FileManager.default.removeItem(
                        at: root.appendingPathComponent("Meetings", isDirectory: true)
                            .appendingPathComponent(id, isDirectory: true))
                }
            }
            madeIDs = []
        }
        super.tearDown()
    }

    private func record(_ id: String, isFinal: Bool) -> MeetingRecord {
        madeIDs.append(id)
        return MeetingRecord(
            id: id, eventID: "e", title: "Weekly sync", start: Date(timeIntervalSince1970: 1000),
            end: Date(timeIntervalSince1970: 2000), invitees: [], lines: [], isFinal: isFinal)
    }

    func testDefaultModelUnderTestsIgnoresTheRealMeetingsFolder() throws {
        // An ad hoc build has no app group folder it may write in: then nothing is seeded and the model must load nothing.
        let realRoot = MeetingRecorder.defaultRoot()
        let id = UUID().uuidString
        var seeded = false
        if let realRoot { seeded = (try? MeetingStore(root: realRoot).save(record(id, isFinal: false))) != nil }
        let model = AppModel(calendar: FakeCalendar(), notifier: FakeNotifier())
        XCTAssertFalse(model.meetings.records.contains { $0.id == id },
                       "Expected a default model under tests to load nothing from the real folder, but it loaded the stored record")
        if let realRoot, seeded {
            let stored = MeetingStore(root: realRoot).load().first { $0.id == id }
            XCTAssertEqual(stored?.isFinal, false,
                           "Expected the stored record to still be unfinished after building the model, but it was changed or removed")
        }
    }

    func testUpsertOnDefaultModelWritesNothingUnderTheRealFolder() throws {
        let realRoot = MeetingRecorder.defaultRoot()
        let model = AppModel(calendar: FakeCalendar(), notifier: FakeNotifier())
        let id = UUID().uuidString
        model.meetings.upsert(record(id, isFinal: true))
        XCTAssertTrue(model.meetings.records.contains { $0.id == id }, "Expected the record to be kept in memory")
        if let realRoot {
            XCTAssertFalse(MeetingStore(root: realRoot).load().contains { $0.id == id },
                           "Expected nothing to be written under the real folder, but the record was saved there")
        }
    }
}
