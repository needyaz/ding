import Foundation
import DingCore

enum LaunchEnvironment {
    /// True when the process is the host of an XCTest run.
    static var isUnderTests: Bool { isUnderTests(environment: ProcessInfo.processInfo.environment) }

    static func isUnderTests(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }
}

/// Stands in for the calendar when the app is the test host: no system calendar object is made.
final class InertCalendar: CalendarSource {
    var access: CalendarAccess { .denied }
    var onChange: (() -> Void)?
    func requestAccess() async {}
    func events(from start: Date, to end: Date) -> [DingEvent] { [] }
    func accounts() -> [CalendarAccount] { [] }
}

/// Stands in for the notification center when the app is the test host: nothing is scheduled or requested.
final class InertNotifier: NotificationScheduling {
    func requestPermission() {}
    func replaceAll(with notifications: [PlannedNotification]) {}
}
