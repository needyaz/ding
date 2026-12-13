import Foundation
import DingCore

enum LaunchEnvironment {
    /// True when the process is the host of an XCTest run, or the XCTest runner itself (`xcrun xctest`, which sets no
    /// configuration file: the unit tests run that way, with the app's code compiled into the test bundle).
    static var isUnderTests: Bool {
        isUnderTests(environment: ProcessInfo.processInfo.environment) || NSClassFromString("XCTestCase") != nil
    }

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

/// Stands in for the recorder helper when the app is the test host: nothing is started and nothing is reported.
final class InertRecorderLauncher: RecorderLaunching {
    private final class Process: RecorderProcess {
        func send(_ command: String) {}
        func terminate() {}
    }

    init() {}

    func launch(arguments: [String],
                onOutput: @escaping @MainActor (Data) -> Void,
                onError: @escaping @MainActor (String) -> Void,
                onExit: @escaping @MainActor (Int32) -> Void) throws -> RecorderProcess {
        Process()
    }
}
