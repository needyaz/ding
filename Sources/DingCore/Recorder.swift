import Foundation

public enum RecorderTrack: String, Equatable, Sendable, Codable { case me, them }

public enum RecorderWarning: Equatable, Hashable, Sendable {
    case noSystemAudio, deviceChanged, noMic, micGone
    /// Set by the app from the recorder's error line, not by the parser.
    case micRefused
    /// Set by the app from the received sound (`CallSoundWatch`), not by the parser.
    case noCallSound
    case other(String)
}

/// Judges from the received sound alone whether the call has been silent: the other side's track has not had a
/// non-zero sample, while the sound received has reached the limit of meeting time.
public struct CallSoundWatch: Equatable, Sendable {
    public static let limitMs = 30_000

    /// Meeting time of silence from the other side, after it was heard, that counts as the call having ended.
    public static let endedLimitMs: Int = 180_000

    private var endMs = 0
    private var heard = false
    private var lastHeardEndMs = 0

    public init() {}

    public mutating func feed(_ chunk: PcmChunk) {
        let chunkEnd = chunk.startMs + chunk.samples.count * 1000 / 16000
        endMs = max(endMs, chunkEnd)
        if chunk.track == .them, chunk.samples.contains(where: { $0 != 0 }) {
            heard = true
            lastHeardEndMs = chunkEnd
        }
    }

    /// True once the other side was heard and the sound received has since run on for the ended limit.
    public var callHasEnded: Bool { heard && endMs - lastHeardEndMs >= Self.endedLimitMs }

    /// True once the sound received has reached the limit and the other side has said nothing; it never comes back after it was false.
    public var isSilent: Bool { !heard && endMs >= Self.limitMs }
}

public enum RecorderFrame: Equatable, Sendable {
    case pcm(track: RecorderTrack, startMs: Int, sampleCount: Int)
    case level(me: Double, them: Double)
    case warning(RecorderWarning)
    case mic(uid: String?, name: String?)
    /// A JSON line with another "t", or a line that is not JSON ("invalid").
    case other(type: String)
}

/// Reads the recorder's standard output: one JSON object per line, where a `pcm` line is followed by raw samples.
public struct RecorderFrameParser {
    private var buffer = Data()
    private var skip = 0
    private var pending: (track: RecorderTrack, startMs: Int)?
    private var payload = Data()
    private var chunks: [PcmChunk] = []

    /// The rate of the samples after a `pcm` line (see the protocol comment in `yogurt-audio`).
    public static let sampleRate: Double = 16000

    public init() {}

    /// Returns and clears the sample payloads of the `pcm` frames fed so far.
    public mutating func takeChunks() -> [PcmChunk] {
        defer { chunks = [] }
        return chunks
    }

    public mutating func feed(_ data: Data) -> [RecorderFrame] {
        buffer.append(data)
        var frames: [RecorderFrame] = []
        while true {
            if skip > 0 {
                let n = min(skip, buffer.count)
                if pending != nil { payload.append(buffer.prefix(n)) }
                buffer.removeFirst(n)
                skip -= n
                if skip > 0 { break }
                finishPayload()
            }
            guard let newline = buffer.firstIndex(of: 0x0A) else { break }
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            let (frame, size) = Self.parse(line)
            skip = size
            if case .pcm(let track, let ms, _) = frame, size > 0 { pending = (track, ms) }
            frames.append(frame)
        }
        return frames
    }

    private mutating func finishPayload() {
        guard let pending else { return }
        self.pending = nil
        let bytes = [UInt8](payload)
        payload = Data()
        let samples = stride(from: 0, to: bytes.count - 3, by: 4).map { i in
            Float(bitPattern: UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24)
        }
        chunks.append(PcmChunk(track: pending.track, startMs: pending.startMs, samples: samples))
    }

    private static func parse(_ line: Data) -> (RecorderFrame, Int) {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = object["t"] as? String else { return (.other(type: "invalid"), 0) }
        switch type {
        case "pcm":
            if let track = (object["track"] as? String).flatMap(RecorderTrack.init(rawValue:)),
               let ms = (object["ms"] as? NSNumber)?.intValue, let n = (object["n"] as? NSNumber)?.intValue, n >= 0 {
                return (.pcm(track: track, startMs: ms, sampleCount: n), n * 4)
            }
            return (.other(type: type), 0)
        case "level":
            if let me = (object["me"] as? NSNumber)?.doubleValue, let them = (object["them"] as? NSNumber)?.doubleValue {
                return (.level(me: me, them: them), 0)
            }
            return (.other(type: type), 0)
        case "warn":
            let code = object["code"] as? String ?? ""
            switch code {
            case "no-system-audio": return (.warning(.noSystemAudio), 0)
            case "device-changed": return (.warning(.deviceChanged), 0)
            case "no-mic": return (.warning(.noMic), 0)
            case "mic-gone": return (.warning(.micGone), 0)
            default: return (.warning(.other(code)), 0)
            }
        case "mic":
            return (.mic(uid: object["uid"] as? String, name: object["name"] as? String), 0)
        default:
            return (.other(type: type), 0)
        }
    }
}

public enum RecorderFailure: Equatable, Sendable { case microphoneDenied, couldNotStart, endedUnexpectedly }

public enum RecorderPhase: Equatable, Sendable {
    case idle, starting, recording(since: Date), stopping, failed(RecorderFailure)
}

public enum RecorderAvailability: Equatable, Sendable {
    case available, needsNewerMacOS, needsAppleSilicon

    public static func check(osVersion: OperatingSystemVersion, isAppleSilicon: Bool) -> RecorderAvailability {
        if !isAppleSilicon { return .needsAppleSilicon }
        let old = osVersion.majorVersion < 14 || (osVersion.majorVersion == 14 && osVersion.minorVersion < 4)
        return old ? .needsNewerMacOS : .available
    }

    public var message: String? {
        switch self {
        case .available: nil
        case .needsNewerMacOS: "Meeting notes need macOS 14.4 or later."
        case .needsAppleSilicon: "Meeting notes need a Mac with Apple silicon."
        }
    }
}

/// The working folder of one recording. The audio in it is never kept.
public struct MeetingFiles: Equatable, Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public var me: URL { directory.appendingPathComponent("me.m4a") }
    public var them: URL { directory.appendingPathComponent("them.m4a") }

    public static func folderName(forEventID id: String) -> String {
        let name = String(id.unicodeScalars.map { s -> Character in
            let ascii = s.isASCII && (CharacterSet.alphanumerics.contains(s) || s == "." || s == "-")
            return ascii ? Character(s) : "_"
        })
        return name.isEmpty ? "meeting" : name
    }

    private static func meetings(_ root: URL) -> URL { root.appendingPathComponent("Meetings", isDirectory: true) }

    public static func make(root: URL, eventID: String) -> MeetingFiles {
        MeetingFiles(directory: meetings(root).appendingPathComponent(folderName(forEventID: eventID), isDirectory: true))
    }

    public static func unused(root: URL, eventID: String) -> MeetingFiles {
        let base = folderName(forEventID: eventID)
        let parent = meetings(root)
        var candidate = parent.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(base)-\(n)", isDirectory: true)
            n += 1
        }
        return MeetingFiles(directory: candidate)
    }

    /// Removes every .m4a file in the folder and nothing else.
    public func deleteAudio() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasSuffix(".m4a") {
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}

public enum RecordingTarget {
    public static func pick(events: [DingEvent], now: Date) -> DingEvent? {
        let timed = events.filter { !$0.isAllDay }
        let current = timed.filter { $0.start <= now && now < $0.end }.max { $0.start < $1.start }
        if let current { return current }
        return timed.filter { $0.start > now && $0.start.timeIntervalSince(now) <= 15 * 60 }.min { $0.start < $1.start }
    }
}

/// Whether Ding transcribes meetings by itself.
public enum AutoTranscribe: String, CaseIterable, Equatable, Sendable {
    case always, never, askEachTime

    public var title: String {
        switch self {
        case .always: "Always"
        case .never: "Never"
        case .askEachTime: "Ask each time"
        }
    }
}

public enum RecordingAction: Equatable, Sendable { case record, stop, none }

public struct RecordingControlContent: Equatable, Sendable {
    public var action: RecordingAction
    public var buttonTitle: String?
    public var caption: String?

    public static func make(availability: RecorderAvailability, target: DingEvent?, phase: RecorderPhase,
                            warnings: Set<RecorderWarning>, now: Date) -> RecordingControlContent {
        func record(_ caption: String) -> RecordingControlContent {
            RecordingControlContent(action: .record, buttonTitle: "Transcribe this meeting", caption: caption)
        }
        func plain(_ caption: String) -> RecordingControlContent {
            RecordingControlContent(action: .none, buttonTitle: nil, caption: caption)
        }
        if let message = availability.message { return plain(message) }
        switch phase {
        case .idle:
            if let target { return record(target.title) }
            return plain("Transcribing is available while a meeting is on.")
        case .starting:
            return plain("Starting to transcribe…")
        case .recording(let since):
            var caption = "Transcribing " + clock(now.timeIntervalSince(since))
            if warnings.contains(.noCallSound), !warnings.contains(.noSystemAudio) {
                caption += " · No sound from the call yet. If others are talking, allow Ding in System Settings, Privacy & Security, Screen & System Audio Recording"
            }
            if warnings.contains(.noSystemAudio) { caption += " · The call's sound is not being captured" }
            if warnings.contains(.micRefused) {
                caption += " · Ding may not use the microphone"
            } else if warnings.contains(.noMic) {
                caption += " · No microphone found"
            }
            return RecordingControlContent(action: .stop, buttonTitle: "Stop transcribing", caption: caption)
        case .stopping:
            return plain("Finishing…")
        case .failed(let failure):
            let text: String
            switch failure {
            case .microphoneDenied: text = "Allow Ding to use the microphone in System Settings, then try again."
            case .couldNotStart: text = "Ding could not start transcribing."
            case .endedUnexpectedly: text = "Transcribing stopped unexpectedly. Its audio was deleted."
            }
            return target == nil ? plain(text) : record(text)
        }
    }

    private static func clock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
