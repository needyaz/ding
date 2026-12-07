import DingCore
import DingIPC
import Foundation

/// Answers requests from the bundled MCP helper. Everything a client can see or do passes through here, so this is
/// where the user's permissions are enforced, on every request (turning a switch off takes effect immediately).
@MainActor
final class ControlService {
    struct Environment {
        /// The meetings the user has chosen to see (their calendar selection and dropdown filters apply).
        var events: () -> [DingEvent]
        var now: () -> Date = { Date() }
        var access: () -> CalendarAccess
        var permissions: () -> ControlPermissions
        var join: (DingEvent) -> Void
        var calendar: () -> Calendar = { .current }
        /// Every stored meeting with its speakers; read only for the recorded-meeting tools.
        var recordings: () -> [RecordedMeeting] = { [] }
    }

    private struct RecordingSource: RecordedMeetingSource {
        let read: () -> [RecordedMeeting]
        func recordedMeetings() -> [RecordedMeeting] { read() }
    }

    /// An assistant that has been talked into it could open meeting after meeting. A person asks for one at a time.
    static let minimumSecondsBetweenOpens: TimeInterval = 3

    private let environment: Environment
    private var lastOpen: Date?

    init(environment: Environment) {
        self.environment = environment
    }

    func handle(_ request: ControlRequest) -> ControlResponse {
        guard let method = ControlMethod(rawValue: request.method) else {
            return .failure(code: "unknown_method", message: "Unknown method \"\(request.method)\".")
        }
        do {
            try authorize(method)
            return .success(try run(method, params: request.params))
        } catch let failure as ControlFailure {
            return .failure(code: failure.code, message: failure.message)
        } catch {
            return .failure(code: "internal_error", message: "Ding couldn't complete that request.")
        }
    }

    // MARK: Permission

    private func authorize(_ method: ControlMethod) throws {
        let permissions = environment.permissions()
        switch method {
        case .getNextMeeting, .listMeetings:
            guard permissions.canReadSchedule else { throw ControlFailure.scheduleAccessOff }
        case .openMeeting:
            guard permissions.canOpenMeetings else { throw ControlFailure.openingOff }
        case .listRecordedMeetings, .getRecordedMeeting:
            // Stored meetings don't depend on calendar access.
            guard permissions.canReadRecordings else { throw ControlFailure.recordingsAccessOff }
            return
        }
        guard environment.access() == .granted else { throw ControlFailure.noCalendarAccess }
    }

    // MARK: Methods

    private func run(_ method: ControlMethod, params: [String: JSONValue]) throws -> JSONValue {
        let now = environment.now()
        let calendar = environment.calendar()
        let source = RecordingSource(read: environment.recordings)

        switch method {
        case .listRecordedMeetings:
            let from = try Self.string(params["from"], named: "from")
            let to = try Self.string(params["to"], named: "to")
            let limit = try Self.integer(params["limit"], named: "limit")
            return try Self.json(RecordedMeetingAPI.list(source, from: from, to: to, limit: limit, timeZone: calendar.timeZone))

        case .getRecordedMeeting:
            guard let id = try Self.string(params["id"], named: "id") else {
                throw ControlFailure.invalidArgument("id must be a non-empty string.")
            }
            return try Self.json(RecordedMeetingAPI.detail(source, id: id, timeZone: calendar.timeZone))

        default:
            return try runSchedule(method, params: params, now: now, calendar: calendar, events: environment.events())
        }
    }

    private func runSchedule(_ method: ControlMethod, params: [String: JSONValue], now: Date, calendar: Calendar,
                             events: [DingEvent]) throws -> JSONValue {
        switch method {
        case .getNextMeeting:
            let next = ControlAPI.nextMeeting(events, now: now, timeZone: calendar.timeZone)
            return .object(["meeting": try next.map(Self.json) ?? .null])

        case .listMeetings:
            let days = try Self.integer(params["days"], named: "days") ?? 1
            let includeAllDay = try Self.boolean(params["include_all_day"], named: "include_all_day") ?? false
            let list = try ControlAPI.upcoming(events, now: now, days: days, includeAllDay: includeAllDay, calendar: calendar)
            return try Self.json(list)

        case .openMeeting:
            let id = try Self.string(params["id"], named: "id")
            let target = try ControlAPI.openTarget(events, now: now, id: id)
            if let lastOpen, now.timeIntervalSince(lastOpen) < Self.minimumSecondsBetweenOpens { throw ControlFailure.tooFast }
            lastOpen = now
            environment.join(target)
            // Opening is allowed without seeing the schedule, so the confirmation mustn't reveal which meeting it was
            // unless the user also allowed that.
            var result: [String: JSONValue] = ["opened": .bool(true)]
            if environment.permissions().canReadSchedule {
                result["meeting"] = try Self.json(ControlAPI.summary(of: target, now: now, timeZone: calendar.timeZone))
            }
            return .object(result)

        case .listRecordedMeetings, .getRecordedMeeting:
            return .null  // answered by `run`
        }
    }

    // MARK: Helpers

    private static func json<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    private static func integer(_ value: JSONValue?, named name: String) throws -> Int? {
        guard let value else { return nil }
        guard let number = value.intValue else { throw ControlFailure.invalidArgument("\(name) must be an integer.") }
        return number
    }

    private static func boolean(_ value: JSONValue?, named name: String) throws -> Bool? {
        guard let value else { return nil }
        guard let flag = value.boolValue else { throw ControlFailure.invalidArgument("\(name) must be true or false.") }
        return flag
    }

    private static func string(_ value: JSONValue?, named name: String) throws -> String? {
        guard let value else { return nil }
        guard let text = value.stringValue, !text.isEmpty else { throw ControlFailure.invalidArgument("\(name) must be a non-empty string.") }
        return text
    }
}
