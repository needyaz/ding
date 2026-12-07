import XCTest
@testable import DingCore

final class RecordingPickTests: DingCoreTestCase {
    private var now: Date { date(2026, 11, 3, 10, 0) }

    func testInProgressWinsOverSoon() {
        let events = [event("soon", now.addingTimeInterval(300)), event("now", now.addingTimeInterval(-600))]
        XCTAssertEqual(RecordingTarget.pick(events: events, now: now)?.id, "now")
    }

    func testLaterStartWinsAmongInProgress() {
        let events = [event("early", now.addingTimeInterval(-1200)), event("late", now.addingTimeInterval(-300))]
        XCTAssertEqual(RecordingTarget.pick(events: events, now: now)?.id, "late")
    }

    func testSoonestUpcomingWithinFifteenMinutes() {
        let events = [event("b", now.addingTimeInterval(600)), event("a", now.addingTimeInterval(300))]
        XCTAssertEqual(RecordingTarget.pick(events: events, now: now)?.id, "a")
        XCTAssertNil(RecordingTarget.pick(events: [event("far", now.addingTimeInterval(16 * 60))], now: now))
    }

    func testAllDayAndNoEventsGiveNil() {
        XCTAssertNil(RecordingTarget.pick(events: [event("day", now.addingTimeInterval(-60), allDay: true)], now: now))
        XCTAssertNil(RecordingTarget.pick(events: [], now: now))
    }
}
