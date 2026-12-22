#if DEBUG
import DingCore
import Foundation

// Made-up data for the App Store screenshots. Nothing here comes from a real calendar, and the screenshot mode
// never reads one: it runs the real views against these fixtures and a frozen clock.

@MainActor
final class ScreenshotCalendar: CalendarSource {
    var access: CalendarAccess { .granted }
    var onChange: (() -> Void)?
    func requestAccess() async {}
    func events(from start: Date, to end: Date) -> [DingEvent] { ScreenshotFixtures.events }
    func accounts() -> [CalendarAccount] { ScreenshotFixtures.accounts }
}

@MainActor
final class SilentNotifier: NotificationScheduling {
    func requestPermission() {}
    func replaceAll(with notifications: [PlannedNotification]) {}
}

final class OffLoginItem: LoginItemService {
    var isEnabled = false
    func register() throws {}
    func unregister() throws {}
}

/// Keeps remembered voices in memory only, so screenshot mode never reads or writes the app's container.
@MainActor
final class ScreenshotVoiceStore: VoiceStoring {
    func load() -> VoiceLibrary { VoiceLibrary() }
    func save(_ library: VoiceLibrary) throws {}
    func erase() throws {}
}

/// Voice work that finds nothing and does nothing.
@MainActor
final class ScreenshotVoiceLines: VoiceStore {
    func themLines() -> [VoiceLine] { [] }
    func prints(lineID: String) -> [VoicePrint]? { nil }
    func setPrints(_ prints: [VoicePrint], lineID: String) throws {}
    func setSpeakerNumber(_ number: Int?, lineID: String) throws {}
}

final class ScreenshotThemAudio: ThemAudioSource {
    func samples(startMs: Int, endMs: Int) -> [Float]? { nil }
}

enum ScreenshotFixtures {
    /// A finished meeting from earlier the same day, with a transcript in three voices: You, Priya and Marcus.
    static let recordedMeeting = MeetingRecord(
        id: "shots-product-sync", eventID: "shots-product-sync", title: "Product sync",
        start: at(day: 0, hour: 9, minute: 0), end: at(day: 0, hour: 9, minute: 30),
        invitees: [
            Invitee(name: "Priya Shah", email: "priya@example.com"),
            Invitee(name: "Marcus Lee", email: "marcus@example.com"),
        ],
        calendarTitle: "Work", service: "Google Meet",
        lines: [
            TranscriptLine(startMs: 4_000, endMs: 9_000, track: .me, text: "Thanks for joining. Let's start with where the launch stands."),
            TranscriptLine(startMs: 11_000, endMs: 19_000, track: .them, text: "Design is done and the build is in review. I expect sign-off by Thursday.", speakerID: "priya"),
            TranscriptLine(startMs: 21_000, endMs: 28_000, track: .them, text: "On my side the release notes are drafted. I only need the final screenshots.", speakerID: "marcus"),
            TranscriptLine(startMs: 30_000, endMs: 35_000, track: .me, text: "Great. I'll send those over this afternoon."),
            TranscriptLine(startMs: 37_000, endMs: 44_000, track: .them, text: "Then we can ship on Friday, as long as nothing comes back from review.", speakerID: "priya"),
            TranscriptLine(startMs: 46_000, endMs: 51_000, track: .them, text: "Sounds good to me. I'll watch the queue.", speakerID: "marcus"),
        ],
        isFinal: true,
        speakers: [
            .voice(id: "me", isMe: true),
            .voice(id: "priya", name: "Priya Shah"),
            .voice(id: "marcus", name: "Marcus Lee"),
        ])

    /// Tuesday 3 November 2026, 9:48 AM in the machine's time zone: Team standup is 12 minutes away.
    static let now = at(day: 0, hour: 9, minute: 48)

    /// Always Gregorian in the machine's time zone, so the frozen date does not depend on the user's calendar or locale settings.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func at(day: Int, hour: Int, minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 3 + day, hour: hour, minute: minute))!
    }

    private struct Calendar_ {
        let id: String
        let title: String
        let color: CalendarColor
    }

    private static let work = Calendar_(id: "work", title: "Work", color: CalendarColor(red: 0.20, green: 0.48, blue: 0.95))
    private static let personal = Calendar_(id: "personal", title: "Personal", color: CalendarColor(red: 0.20, green: 0.70, blue: 0.40))
    private static let family = Calendar_(id: "family", title: "Family", color: CalendarColor(red: 0.90, green: 0.35, blue: 0.40))
    private static let team = Calendar_(id: "team", title: "Team Events", color: CalendarColor(red: 0.62, green: 0.40, blue: 0.85))

    private static func meeting(
        _ title: String, day: Int, _ hour: Int, _ minute: Int, minutes: Int,
        in calendar: Calendar_, service: MeetingService? = nil, response: ResponseStatus = .accepted
    ) -> DingEvent {
        let start = at(day: day, hour: hour, minute: minute)
        return DingEvent(
            id: "\(day)-\(hour)-\(minute)-\(title)", title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
            calendarID: calendar.id, calendarTitle: calendar.title, calendarColor: calendar.color, response: response,
            link: service.map { MeetingLink(service: $0, url: URL(string: "https://example.com/\(title.hashValue.magnitude)")!) }
        )
    }

    private static func allDay(_ title: String, day: Int, in calendar: Calendar_) -> DingEvent {
        let start = ScreenshotFixtures.calendar.startOfDay(for: at(day: day, hour: 0, minute: 0))
        return DingEvent(
            id: "allday-\(day)-\(title)", title: title, start: start, end: start.addingTimeInterval(86_399), isAllDay: true,
            calendarID: calendar.id, calendarTitle: calendar.title, calendarColor: calendar.color
        )
    }

    static let events: [DingEvent] = [
        meeting("Team standup", day: 0, 10, 0, minutes: 15, in: work, service: .googleMeet),
        meeting("Design review", day: 0, 11, 0, minutes: 60, in: work, service: .zoom),
        meeting("Lunch with Maya", day: 0, 12, 30, minutes: 60, in: personal),
        meeting("1:1 with Jordan", day: 0, 14, 0, minutes: 30, in: work, service: .teams),
        meeting("Quarterly planning", day: 0, 15, 30, minutes: 60, in: team, service: .webex, response: .maybe),
        meeting("Roadmap review", day: 0, 15, 45, minutes: 45, in: work, service: .zoom),
        allDay("Mom's birthday", day: 1, in: family),
        meeting("Product sync", day: 1, 9, 0, minutes: 30, in: work, service: .zoom),
        meeting("Dentist", day: 1, 13, 0, minutes: 45, in: personal),
        meeting("Customer call", day: 1, 15, 0, minutes: 45, in: work, service: .googleMeet, response: .notResponded),
        meeting("Offsite planning", day: 2, 10, 30, minutes: 60, in: team, service: .teams),
        meeting("Piano lesson", day: 2, 16, 0, minutes: 45, in: family),
    ]

    static var accounts: [CalendarAccount] {
        func info(_ c: Calendar_) -> CalendarInfo { CalendarInfo(id: c.id, title: c.title, color: c.color) }
        return [
            CalendarAccount(title: "iCloud", calendars: [info(family), info(personal)]),
            CalendarAccount(title: "Work", calendars: [info(team), info(work)]),
        ]
    }

    /// Preferences as the screenshots show them, in a private suite so the real settings are never touched.
    static func makeDefaults() -> UserDefaults {
        let name = "blue.luci.Ding.screenshots"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @MainActor
    static func configure(_ defaults: UserDefaults) {
        Pref.defaults = defaults
        Pref.registerDefaults()
        defaults.set(false, forKey: Pref.use24Hour)
        defaults.set(2, forKey: Pref.rangeDays)
        defaults.set(AlertMode.fullScreen.rawValue, forKey: Pref.alertMode)
        defaults.set(1, forKey: Pref.alertLeadMinutes)
        defaults.set(5, forKey: Pref.notifyLeadMinutes)
        defaults.set(true, forKey: Pref.controlReadSchedule)
        defaults.set(true, forKey: Pref.controlOpenMeetings)
    }
}
#endif
