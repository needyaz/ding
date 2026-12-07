import Foundation
import Observation
import DingCore

/// One voice of the other side in a finished meeting.
struct MeetingVoiceSummary: Equatable, Sendable {
    var voiceID: String
    /// The user set or confirmed its name in that meeting.
    var isUserNamed: Bool
    var print: VoicePrint
    var lineCount: Int
    var sample: String?
    var meetingEnd: Date
}

/// What the service needs from the transcript store.
@MainActor
protocol MeetingVoiceAccess: AnyObject {
    func voices(inMeeting id: String) -> [MeetingVoiceSummary]
    /// Every line of that voice in that meeting gets the name, as a name the user set.
    func setLabel(meetingID: String, voiceID: String, name: String)
    func meetingEnd(_ id: String) -> Date?
}

/// Keeps the remembered voices (numbers only, on this Mac) and the rules for filling and changing them.
@MainActor @Observable
final class VoiceMemoryService {
    private(set) var library: VoiceLibrary
    private(set) var lastNotice: String?
    /// The meeting in which the user named the voice that `lastNotice` is about.
    private(set) var lastNoticeMeetingID: String?
    /// The switch whose explanation screen is due; nil when none.
    private(set) var pendingSwitch: VoiceKinds?
    /// Bumped when the library or a switch changes, so derived names and views refresh.
    private(set) var revision = 0

    @ObservationIgnored let store: VoiceStoring
    @ObservationIgnored private let access: MeetingVoiceAccess
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let now: () -> Date
    /// "meeting id, voice id" pairs the user named, which the end-of-meeting pass leaves alone.
    @ObservationIgnored private var named: Set<[String]> = []

    init(store: VoiceStoring, access: MeetingVoiceAccess, preferences: Preferences, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.access = access
        self.preferences = preferences
        self.now = now
        self.library = store.load()
    }

    // MARK: Switches

    /// Turning on waits for the explanation screen; turning off takes effect at once.
    func setRemember(_ kind: VoiceKinds, to on: Bool) {
        if on {
            let already = kind == .named ? preferences.rememberNamedVoices : preferences.rememberUnknownVoices
            if !already { pendingSwitch = kind }
        } else {
            if kind == .named { preferences.rememberNamedVoices = false }
            if kind == .unknown { preferences.rememberUnknownVoices = false }
            if pendingSwitch == kind { pendingSwitch = nil }
        }
        revision += 1
    }

    func confirmExplanation() {
        if pendingSwitch == .named { preferences.rememberNamedVoices = true }
        if pendingSwitch == .unknown { preferences.rememberUnknownVoices = true }
        pendingSwitch = nil
        revision += 1
    }

    func cancelExplanation() {
        pendingSwitch = nil
        revision += 1
    }

    var remembersNamed: Bool { _ = revision; return preferences.rememberNamedVoices }
    var remembersUnknown: Bool { _ = revision; return preferences.rememberUnknownVoices }

    // MARK: Meetings

    /// A meeting's transcript is final and its voices are grouped.
    func meetingEnded(id: String) {
        if preferences.rememberUnknownVoices {
            for voice in access.voices(inMeeting: id) where !voice.isUserNamed && !named.contains([id, voice.voiceID]) {
                library.rememberUnknown(print: voice.print, lineCount: voice.lineCount, meetingID: id,
                                        meetingEnd: voice.meetingEnd, sample: voice.sample)
            }
            changed()
        }
        housekeeping()
    }

    /// The user set or confirmed a name for a voice of a meeting.
    func userNamedVoice(meetingID: String, voiceID: String, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let voice = access.voices(inMeeting: meetingID).first(where: { $0.voiceID == voiceID }) else { return }
        named.insert([meetingID, voiceID])
        let unknown = preferences.rememberUnknownVoices ? linkedUnknown(meetingID: meetingID, print: voice.print) : nil
        if let unknown {
            let others = library.name(unknown.id, as: name).filter { $0 != meetingID }
            let count = relabel(meetings: others, print: unknown.print, name: name)
            lastNotice = VoiceMemoryText.updatedNotice(name: name, meetings: count)
            lastNoticeMeetingID = meetingID
        } else if preferences.rememberNamedVoices {
            library.rememberNamed(name: name, print: voice.print, lineCount: voice.lineCount, meetingID: meetingID,
                                  meetingEnd: voice.meetingEnd, sample: voice.sample)
        }
        changed()
    }

    private func linkedUnknown(meetingID: String, print: VoicePrint) -> RememberedVoice? {
        library.voices
            .filter { !$0.isNamed && $0.meetingIDs.contains(meetingID) }
            .map { ($0, $0.print.similarity(to: print)) }
            .filter { VoiceMemory.links($0.1) }
            .max { $0.1 < $1.1 }?.0
    }

    /// Names the voice of each meeting that sounds like `print` and has no user-set name; returns how many.
    private func relabel(meetings: [String], print: VoicePrint, name: String) -> Int {
        var count = 0
        for meeting in meetings {
            let candidates = access.voices(inMeeting: meeting).filter { !$0.isUserNamed }
                .map { ($0, $0.print.similarity(to: print)) }
                .filter { VoiceMemory.links($0.1) }
            guard let best = candidates.max(by: { $0.1 < $1.1 })?.0 else { continue }
            access.setLabel(meetingID: meeting, voiceID: best.voiceID, name: name)
            count += 1
        }
        return count
    }

    // MARK: The Voices tab

    func rename(_ id: UUID, to name: String) {
        guard let before = library.voices.first(where: { $0.id == id }) else { return }
        let ids = library.name(id, as: name)
        if !before.isNamed, !ids.isEmpty {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = relabel(meetings: ids, print: before.print, name: trimmed)
        }
        changed()
    }

    func merge(_ from: UUID, into: UUID) {
        guard let source = library.voices.first(where: { $0.id == from }),
              let target = library.voices.first(where: { $0.id == into }), from != into else { return }
        library.merge(from, into: into)
        if let name = library.voices.first(where: { $0.id == into })?.name {
            _ = relabel(meetings: source.meetingIDs, print: source.print, name: name)
            let covered = Set(source.meetingIDs)
            _ = relabel(meetings: target.meetingIDs.filter { !covered.contains($0) }, print: target.print, name: name)
        }
        changed()
    }

    func delete(_ id: UUID) {
        library.delete(id)
        changed()
    }

    func forgetUnknown() {
        library.forgetUnknown()
        changed()
    }

    func forgetAll() {
        library.forgetAll()
        try? store.save(library)
        try? store.erase()
        revision += 1
    }

    /// Drops unknown voices past their lifetime.
    func housekeeping() {
        library.expire(now: now())
        changed()
    }

    private func changed() {
        try? store.save(library)
        revision += 1
    }
}
