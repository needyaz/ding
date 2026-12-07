import XCTest
import DingCore
@testable import Ding

final class MeetingStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingStoreTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func record(_ id: String, title: String = "T") -> MeetingRecord {
        MeetingRecord(id: id, eventID: "e", title: title, start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 2000),
                      lines: [TranscriptLine(startMs: 0, endMs: 10, track: .me, text: "hi")], isFinal: true)
    }

    func testSaveThenLoad() throws {
        let store = MeetingStore(root: root)
        try store.save(record("a"))
        XCTAssertEqual(store.load(), [record("a")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Meetings/a/meeting.json").path))
    }

    func testSavingTwiceKeepsTheSecond() throws {
        let store = MeetingStore(root: root)
        try store.save(record("a", title: "one"))
        try store.save(record("a", title: "two"))
        XCTAssertEqual(store.load().map(\.title), ["two"])
    }

    func testACorruptFileIsSkipped() throws {
        let store = MeetingStore(root: root)
        try store.save(record("a"))
        let bad = root.appendingPathComponent("Meetings/b", isDirectory: true)
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: bad.appendingPathComponent("meeting.json"))
        XCTAssertEqual(store.load().map(\.id), ["a"])
    }

    func testNoRootSavesNothing() throws {
        let store = MeetingStore(root: nil)
        try store.save(record("a"))
        XCTAssertEqual(store.load(), [])
    }

    func testSavedSpeakersAreReadBackAndUnstoredMeetingsAreLeftAlone() throws {
        let store = MeetingStore(root: root)
        try store.save(record("a", title: "kept"))
        let line = TranscriptLine(startMs: 0, endMs: 10, track: .them, text: "hi", speakerNumber: 1)
        XCTAssertTrue(store.saveSpeakers(meetingID: "a", speakers: [.voice(id: "1", name: "Kim", isUserSet: true)], lines: [line]))
        XCTAssertFalse(store.saveSpeakers(meetingID: "b", speakers: [], lines: []))
        let reread = store.load()
        XCTAssertEqual(reread.map(\.id), ["a"])
        XCTAssertEqual(reread.first?.title, "kept")
        XCTAssertEqual(reread.first?.speakers?.map(\.label), ["Kim"])
        XCTAssertEqual(reread.first?.lines, [line])
        XCTAssertEqual(store.knownNames(), ["Kim"])
    }
}
