import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindAutoStopFollowsCalendarTests: IsolatedDefaultsTestCase {
    private func startedModel(_ event: DingEvent) throws -> (AppModel, FakeCalendar, FakeRecorderLauncher) {
        Pref.autoTranscribeSetting = .always
        let calendar = FakeCalendar()
        calendar.stubEvents = [event]
        calendar.access = .granted
        let m = AppModel.test(calendar: calendar)
        m.reload()
        let fake = try XCTUnwrap(m.recorder.launcher as? FakeRecorderLauncher)
        XCTAssertEqual(fake.launches.count, 1, "Expected transcribing to start by itself for the meeting that is on")
        fake.emitLine("{\"t\":\"level\",\"me\":0,\"them\":0}")
        return (m, calendar, fake)
    }

    func testExtendedMeetingKeepsTranscribingPastOldEnd() throws {
        let original = DingEvent.test("m", startingIn: -60)
        let (m, calendar, _) = try startedModel(original)
        var moved = original
        moved.end = original.end.addingTimeInterval(15 * 60)
        calendar.stubEvents = [moved]
        m.reload()
        m.followMeetings(now: original.end.addingTimeInterval(60))
        XCTAssertNotEqual(m.recorder.phase, .stopping,
                          "Expected transcribing to go on after the old end because the meeting was extended, but it stopped")
        m.followMeetings(now: moved.end)
        XCTAssertEqual(m.recorder.phase, .stopping, "Expected transcribing to stop at the new, extended end")
    }

    func testShortenedMeetingStopsAtNewEnd() throws {
        let original = DingEvent.test("m", startingIn: -60)
        let (m, calendar, _) = try startedModel(original)
        var moved = original
        moved.end = original.start.addingTimeInterval(10 * 60)
        calendar.stubEvents = [moved]
        m.reload()
        m.followMeetings(now: moved.end.addingTimeInterval(60))
        XCTAssertEqual(m.recorder.phase, .stopping,
                       "Expected transcribing to stop after the new, earlier end, but it kept going until the old end")
    }

    func testReloadStopsWhenMeetingWasShortenedIntoThePast() throws {
        let original = DingEvent.test("m", startingIn: -60)
        let (m, calendar, _) = try startedModel(original)
        var moved = original
        moved.end = Date().addingTimeInterval(-5)
        calendar.stubEvents = [moved]
        m.reload()
        XCTAssertEqual(m.recorder.phase, .stopping,
                       "Expected reload to stop transcribing when the calendar now says the meeting already ended")
    }
}
