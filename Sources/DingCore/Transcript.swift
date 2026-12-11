import Foundation

public struct TranscriptLine: Equatable, Hashable, Sendable, Codable, Identifiable {
    public var startMs: Int
    public var endMs: Int
    public var track: RecorderTrack
    /// Never empty or only spaces.
    public var text: String
    /// Which voice on the other side said it, 1 = the most heard; set after the meeting, only on `them` lines.
    public var speakerNumber: Int?
    /// The voice prints of the line's windows, kept for telling voices apart; no audio.
    public var prints: [VoicePrint]?
    /// Set by a merge or split; otherwise the voice follows the track and `speakerNumber`.
    public var explicitSpeakerID: String?
    public var id: String { "\(track.rawValue)-\(startMs)" }

    /// Which speaker said it: "me" for the microphone, else the voice number (1 when unknown) unless set.
    public var speakerID: String {
        get { explicitSpeakerID ?? (track == .me ? "me" : String(speakerNumber ?? 1)) }
        set { explicitSpeakerID = newValue }
    }

    public init(startMs: Int, endMs: Int, track: RecorderTrack, text: String,
                speakerNumber: Int? = nil, prints: [VoicePrint]? = nil, speakerID: String? = nil) {
        self.startMs = startMs
        self.endMs = endMs
        self.track = track
        self.text = text
        self.speakerNumber = speakerNumber
        self.prints = prints
        self.explicitSpeakerID = speakerID
    }

    private enum CodingKeys: String, CodingKey {
        case startMs, endMs, track, text, speakerNumber, prints
        case explicitSpeakerID = "speakerID"
    }
}

public enum SpeechProblem: String, Equatable, Sendable, Codable { case unavailable, notAuthorized }

public struct PcmChunk: Equatable, Sendable {
    public var track: RecorderTrack
    public var startMs: Int
    public var samples: [Float]

    public init(track: RecorderTrack, startMs: Int, samples: [Float]) {
        self.track = track
        self.startMs = startMs
        self.samples = samples
    }
}

/// One recorded meeting with its transcript, as kept on this Mac.
/// Why Ding stopped transcribing by itself.
public enum TranscriptStopReason: String, Equatable, Sendable, Codable {
    case callEnded, quiet, calendarEnd, macAsleep
}

public struct MeetingRecord: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var eventID: String
    public var title: String
    public var start: Date
    public var end: Date
    public var invitees: [Invitee]
    public var calendarTitle: String?
    public var service: String?
    public var lines: [TranscriptLine]
    public var isFinal: Bool
    public var speechNote: SpeechProblem?
    /// Who spoke, as stored; nil until the meeting's speakers are first stored.
    public var speakers: [MeetingSpeaker]?
    /// Why Ding stopped it, set once the record is final; nil for a stop by hand and any other end.
    public var stopReason: TranscriptStopReason?
    /// What the call window showed while transcribing; nil when no reading was taken.
    public var callReadings: [CallReading]?
    /// The user's name as the meeting's invite gives it; nil when the invite has none.
    public var myName: String?

    public init(id: String, eventID: String, title: String, start: Date, end: Date, invitees: [Invitee] = [],
                calendarTitle: String? = nil, service: String? = nil, lines: [TranscriptLine] = [],
                isFinal: Bool = false, speechNote: SpeechProblem? = nil, speakers: [MeetingSpeaker]? = nil,
                stopReason: TranscriptStopReason? = nil, callReadings: [CallReading]? = nil,
                myName: String? = nil) {
        self.id = id
        self.eventID = eventID
        self.title = title
        self.start = start
        self.end = end
        self.invitees = invitees
        self.calendarTitle = calendarTitle
        self.service = service
        self.lines = lines
        self.isFinal = isFinal
        self.speechNote = speechNote
        self.speakers = speakers
        self.stopReason = stopReason
        self.callReadings = callReadings
        self.myName = myName
    }

    /// From the last line's end, or `end - start` when there are no lines; never negative.
    public var durationSeconds: Int {
        if let last = lines.last { return max(0, last.endMs / 1000) }
        return max(0, Int(end.timeIntervalSince(start)))
    }
}

public enum TranscriptFormat {
    /// Whole seconds as m:ss, or h:mm:ss from an hour; negative counts as 0.
    public static func clock(ms: Int) -> String {
        let total = max(0, ms) / 1000
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    public static func row(_ line: TranscriptLine) -> String {
        let who: String
        if line.track == .me {
            who = "You"
        } else if let number = line.speakerNumber {
            who = SpeakerLabel.text(forNumber: number)
        } else {
            who = "Others"
        }
        return "\(clock(ms: line.startMs)) \(who): \(line.text)"
    }

    public static func listTitle(_ m: MeetingRecord) -> String {
        m.title.isEmpty ? "Meeting" : m.title
    }

    public static func length(_ m: MeetingRecord) -> String {
        clock(ms: m.durationSeconds * 1000)
    }

    public static func speechMessage(_ p: SpeechProblem) -> String {
        switch p {
        case .unavailable: "Speech recognition is not available, so there is no transcript. The audio was deleted."
        case .notAuthorized: "No transcript: allow Ding to use speech recognition in System Settings. The audio was deleted."
        }
    }

    /// The existing lines plus the new ones, a new line replacing an existing one with the same id, sorted by
    /// start with the microphone first on a tie. Lines with no text are dropped.
    public static func merge(_ lines: [TranscriptLine], adding: [TranscriptLine]) -> [TranscriptLine] {
        var byID: [String: TranscriptLine] = [:]
        for line in lines + adding { byID[line.id] = line }
        return byID.values
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { a, b in
                if a.startMs != b.startMs { return a.startMs < b.startMs }
                if a.track != b.track { return a.track == .me }
                return false
            }
    }
}

public struct TranscriptDisplayLine: Equatable, Sendable {
    public var clock: String
    public var speaker: MeetingSpeaker
    public var text: String

    public init(clock: String, speaker: MeetingSpeaker, text: String) {
        self.clock = clock
        self.speaker = speaker
        self.text = text
    }
}

public struct MeetingsWindowContent: Equatable, Sendable {
    public static let deleteLabel = "Delete"
    public static let deleteConfirmationTitle = "Delete this meeting?"
    public static let cancelLabel = "Cancel"

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var dateLine: String
        public var length: String
        public var isRecording: Bool
        /// A meeting still being transcribed cannot be deleted.
        public var canDelete: Bool { !isRecording }

        public init(id: String, title: String, dateLine: String, length: String, isRecording: Bool) {
            self.id = id
            self.title = title
            self.dateLine = dateLine
            self.length = length
            self.isRecording = isRecording
        }
    }

    public var rows: [Row]
    public var emptyListText: String?
    public var transcriptRows: [String]
    /// Per transcript line: the start time, who spoke and the text, for drawing the speaker apart.
    public var transcriptLines: [TranscriptDisplayLine]
    public var detailText: String?

    public init(rows: [Row], emptyListText: String?, transcriptRows: [String], detailText: String?,
                transcriptLines: [TranscriptDisplayLine] = []) {
        self.transcriptLines = transcriptLines
        self.rows = rows
        self.emptyListText = emptyListText
        self.transcriptRows = transcriptRows
        self.detailText = detailText
    }

    public static func make(meetings: [MeetingRecord], recordingID: String? = nil, selectedID: String? = nil,
                            dateFormatter: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }) -> MeetingsWindowContent {
        let rows = meetings.sorted { $0.start > $1.start }.map {
            Row(id: $0.id, title: TranscriptFormat.listTitle($0), dateLine: dateFormatter($0.start),
                length: TranscriptFormat.length($0), isRecording: $0.id == recordingID)
        }
        var content = MeetingsWindowContent(
            rows: rows, emptyListText: meetings.isEmpty ? "No transcribed meetings yet." : nil,
            transcriptRows: [], detailText: "Select a meeting.")
        guard let selected = meetings.first(where: { $0.id == selectedID }) else { return content }
        let labels = MeetingVoiceLabels.make(
            lines: selected.lines.map { ($0.track.rawValue, $0.speakerNumber, $0.text) },
            candidates: selected.invitees.filter { $0.response != .declined })
        content.transcriptLines = zip(selected.lines, labels.speakers).map { line, derived in
            let stored = selected.speakers?.first { $0.id == line.speakerID }
            return TranscriptDisplayLine(clock: TranscriptFormat.clock(ms: line.startMs), speaker: stored ?? derived, text: line.text)
        }
        content.transcriptRows = content.transcriptLines.map { "\($0.clock) \($0.speaker.text): \($0.text)" }
        if let note = selected.speechNote {
            content.detailText = TranscriptFormat.speechMessage(note)
        } else if selected.lines.isEmpty {
            content.detailText = selected.isFinal
                ? "No speech was recognised, so there is no transcript. The audio was deleted."
                : "No transcript lines yet."
        } else {
            content.detailText = nil
        }
        return content
    }
}
