import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindAppModelMeetingsTests: IsolatedDefaultsTestCase {
    private func model(events: [DingEvent]) -> AppModel {
        let calendar = FakeCalendar()
        calendar.stubEvents = events
        calendar.access = .granted
        let model = AppModel.test(calendar: calendar, speech: FakeSpeechTranscriber())
        model.reload()
        return model
    }

    private func waitFor(_ what: String, _ cond: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 where !cond() { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(cond(), "Expected \(what) within five seconds")
    }

    private func record(_ model: AppModel, text: String, count: Int) async throws {
        let fake = try XCTUnwrap(model.recorder.launcher as? FakeRecorderLauncher)
        let speech = try XCTUnwrap(model.recorder.speech as? FakeSpeechTranscriber)
        model.startRecording()
        await waitFor("two sessions") { speech.sessions.count >= 2 * count }
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        let files = try XCTUnwrap(model.recorder.files)
        try Data([1]).write(to: files.me)
        try Data([1]).write(to: files.them)
        let session = speech.sessions[2 * (count - 1)]
        session.say([TranscriptLine(startMs: 0, endMs: 400, track: session.track, text: text + " one"),
                     TranscriptLine(startMs: 2000, endMs: 2400, track: session.track, text: text + " two")])
        model.stopRecording()
        fake.exit(0, launch: count - 1)
        await waitFor("the record to be final") { model.meetings.records.filter(\.isFinal).count == count }
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.me.path), "Expected me.m4a deleted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.them.path), "Expected them.m4a deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.directory.appendingPathComponent("meeting.json").path),
                      "Expected meeting.json kept")
    }

    func testRecordingLeavesASavedTranscript() async throws {
        let model = model(events: [.test("now", startingIn: -60)])
        try await record(model, text: "hello", count: 1)
        XCTAssertEqual(model.meetings.records.count, 1)
        let rec = try XCTUnwrap(model.meetings.records.first)
        XCTAssertEqual(rec.lines.map(\.text), ["hello one", "hello two"])
        XCTAssertTrue(rec.isFinal)
    }

    func testRecordingTwiceGivesTwoRecords() async throws {
        let model = model(events: [.test("now", startingIn: -60)])
        try await record(model, text: "a", count: 1)
        try await record(model, text: "b", count: 2)
        XCTAssertEqual(model.meetings.records.count, 2, "Expected two records for two recordings")
        XCTAssertEqual(Set(model.meetings.records.flatMap { $0.lines.map(\.text) }), ["a one", "a two", "b one", "b two"])
        XCTAssertEqual(Set(model.meetings.records.map(\.id)).count, 2)
    }

    func testStoreRoundTripAndLayout() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BlindStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MeetingStore(root: dir)
        let m = MeetingRecord(id: "m1", eventID: "e", title: "T", start: Date(timeIntervalSince1970: 100), end: Date(timeIntervalSince1970: 200),
                              lines: [TranscriptLine(startMs: 0, endMs: 10, track: .me, text: "x")], isFinal: true)
        try store.save(m)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Meetings/m1/meeting.json").path))
        XCTAssertEqual(store.load(), [m])
        var m2 = m; m2.title = "Second"
        try store.save(m2)
        XCTAssertEqual(store.load(), [m2], "Expected the second save to replace the first")
        let bad = dir.appendingPathComponent("Meetings/bad")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: bad.appendingPathComponent("meeting.json"))
        XCTAssertEqual(store.load(), [m2], "Expected the corrupt file to be left out")
        let none = MeetingStore(root: nil)
        XCTAssertEqual(none.load(), [])
        XCTAssertNoThrow(try none.save(m))
    }

    func testModelListsPastMeetingsNewestFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BlindPast-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MeetingStore(root: dir)
        for (id, t) in [("old", 100.0), ("new", 900.0)] {
            try store.save(MeetingRecord(id: id, eventID: id, title: id, start: Date(timeIntervalSince1970: t),
                                         end: Date(timeIntervalSince1970: t + 60), isFinal: true))
        }
        let meetings = MeetingsModel(store: store)
        let model = AppModel.test(meetings: meetings)
        XCTAssertEqual(model.meetings.records.map(\.id), ["new", "old"], "Expected newest first")
    }
}
