import Foundation

// Recorded meetings as an AI assistant may read them, once the user has allowed it. Pure logic: the app hands in
// the stored meetings. There is no field for voice prints, audio, file paths or the event behind a record.

/// One stored meeting as the control service needs it: the record and its speakers as the Meetings window shows them.
public struct RecordedMeeting: Equatable, Sendable {
    public var record: MeetingRecord
    /// "You" first when the meeting has microphone lines.
    public var speakers: [MeetingSpeaker]

    public init(record: MeetingRecord, speakers: [MeetingSpeaker]) {
        self.record = record
        self.speakers = speakers
    }
}

public protocol RecordedMeetingSource {
    /// Every stored meeting, in any order. Pure read; never touches audio or voice prints.
    func recordedMeetings() -> [RecordedMeeting]
}

public struct RecordedMeetingSummary: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// ISO 8601 with the UTC offset, as `MeetingSummary` writes it.
    public var start: String
    public var end: String
    public var lengthMinutes: Int
    public var calendar: String
    public var service: String?
    public var speakers: [String]

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(lengthMinutes, forKey: .lengthMinutes)
        try container.encode(calendar, forKey: .calendar)
        try container.encode(service, forKey: .service)
        try container.encode(speakers, forKey: .speakers)
    }

    enum CodingKeys: String, CodingKey {
        case id, title, start, end, calendar, service, speakers
        case lengthMinutes = "length_minutes"
    }
}

public struct RecordedMeetingList: Codable, Equatable, Sendable {
    public var meetings: [RecordedMeetingSummary]
    /// True when more met the filter than were returned.
    public var truncated: Bool
}

public struct RecordedMeetingDetail: Codable, Equatable, Sendable {
    public struct InviteeEntry: Codable, Equatable, Sendable {
        public var name: String
        public var email: String?
        public var response: String
        public var organizer: Bool

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(name, forKey: .name)
            try container.encode(email, forKey: .email)
            try container.encode(response, forKey: .response)
            try container.encode(organizer, forKey: .organizer)
        }

        enum CodingKeys: String, CodingKey { case name, email, response, organizer }
    }

    public struct SpeakerEntry: Codable, Equatable, Sendable {
        public var label: String
        /// "you", "confirmed", "unsure" or "unnamed".
        public var status: String
    }

    public struct LineEntry: Codable, Equatable, Sendable {
        public var startSeconds: Int
        public var endSeconds: Int
        public var speaker: String
        public var unsure: Bool
        public var text: String

        enum CodingKeys: String, CodingKey {
            case speaker, unsure, text
            case startSeconds = "start_seconds"
            case endSeconds = "end_seconds"
        }
    }

    public var id: String
    public var title: String
    public var start: String
    public var end: String
    public var calendar: String
    public var service: String?
    public var invitees: [InviteeEntry]
    public var speakers: [SpeakerEntry]
    public var transcript: [LineEntry]

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(calendar, forKey: .calendar)
        try container.encode(service, forKey: .service)
        try container.encode(invitees, forKey: .invitees)
        try container.encode(speakers, forKey: .speakers)
        try container.encode(transcript, forKey: .transcript)
    }

    enum CodingKeys: String, CodingKey {
        case id, title, start, end, calendar, service, invitees, speakers, transcript
    }
}

public enum RecordedMeetingAPI {
    public static let defaultLimit = 50
    public static let maxLimit = 200

    public static func list(_ source: RecordedMeetingSource, from: String?, to: String?, limit: Int?,
                            timeZone: TimeZone = .current) throws -> RecordedMeetingList {
        let limit = limit ?? defaultLimit
        guard (1...maxLimit).contains(limit) else {
            throw ControlFailure.invalidArgument("limit must be between 1 and \(maxLimit), but was \(limit).")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let first = try from.map { try day($0, named: "from", calendar: calendar) }
        let last = try to.map { try day($0, named: "to", calendar: calendar) }
        if let first, let last, first > last {
            throw ControlFailure.invalidArgument("from must not be after to.")
        }
        let lower = first
        let upper = last.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }

        let matching = source.recordedMeetings()
            .filter { $0.record.isFinal }
            .filter { meeting in
                let start = meeting.record.start
                return (lower.map { start >= $0 } ?? true) && (upper.map { start < $0 } ?? true)
            }
            .sorted { a, b in
                a.record.start != b.record.start ? a.record.start > b.record.start : a.record.id < b.record.id
            }
        let formatter = isoFormatter(timeZone)
        let meetings = matching.prefix(limit).map { meeting in
            RecordedMeetingSummary(
                id: meeting.record.id,
                title: meeting.record.title,
                start: formatter.string(from: meeting.record.start),
                end: formatter.string(from: meeting.record.end),
                lengthMinutes: max(0, Int((Double(meeting.record.durationSeconds) / 60).rounded())),
                calendar: meeting.record.calendarTitle ?? "",
                service: meeting.record.service,
                speakers: meeting.speakers.map(\.label)
            )
        }
        return RecordedMeetingList(meetings: Array(meetings), truncated: matching.count > limit)
    }

    public static func detail(_ source: RecordedMeetingSource, id: String,
                              timeZone: TimeZone = .current) throws -> RecordedMeetingDetail {
        guard let meeting = source.recordedMeetings().first(where: { $0.record.id == id && $0.record.isFinal }) else {
            throw ControlFailure.recordingNotFound(id)
        }
        let record = meeting.record
        let formatter = isoFormatter(timeZone)
        let lines = record.lines.enumerated()
            .sorted { a, b in
                if a.element.startMs != b.element.startMs { return a.element.startMs < b.element.startMs }
                if a.element.track != b.element.track { return a.element.track == .me }
                return a.offset < b.offset
            }
            .map(\.element)
        return RecordedMeetingDetail(
            id: record.id,
            title: record.title,
            start: formatter.string(from: record.start),
            end: formatter.string(from: record.end),
            calendar: record.calendarTitle ?? "",
            service: record.service,
            invitees: record.invitees.map {
                .init(name: $0.name, email: $0.email, response: $0.response.rawValue, organizer: $0.isOrganizer)
            },
            speakers: meeting.speakers.map { .init(label: $0.label, status: status(of: $0)) },
            transcript: lines.map { line in
                let speaker = meeting.speakers.first { $0.id == line.speakerID }
                let label = speaker?.label
                    ?? (line.track == .me ? "You" : SpeakerLabel.text(forNumber: Int(line.speakerID) ?? 1))
                return .init(startSeconds: line.startMs / 1000, endSeconds: line.endMs / 1000,
                             speaker: label, unsure: speaker?.isGuess ?? false, text: line.text)
            }
        )
    }

    private static func status(of speaker: MeetingSpeaker) -> String {
        if speaker.isMe { return "you" }
        if speaker.isGuess { return "unsure" }
        return speaker.name == nil ? "unnamed" : "confirmed"
    }

    private static func isoFormatter(_ timeZone: TimeZone) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }

    /// The start of a `YYYY-MM-DD` day, or an `invalidArgument` saying what was expected.
    private static func day(_ text: String, named name: String, calendar: Calendar) throws -> Date {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        let expected = ControlFailure.invalidArgument("\(name) must be a date written YYYY-MM-DD, such as 2026-10-31.")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              text.allSatisfy({ $0 == "-" || ("0"..."9").contains($0) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth))
        else { throw expected }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == dayOfMonth else { throw expected }
        return date
    }
}
