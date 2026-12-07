import Foundation
import Observation
import DingCore

/// Where the voice work reads a meeting's other-side lines and keeps their prints and speaker numbers.
@MainActor
protocol VoiceStore: AnyObject {
    func themLines() -> [VoiceLine]
    func prints(lineID: String) -> [VoicePrint]?
    func setPrints(_ prints: [VoicePrint], lineID: String) throws
    func setSpeakerNumber(_ number: Int?, lineID: String) throws
    /// Saves what the setters changed; they may only hold it in memory until then.
    func flush() throws
}

extension VoiceStore {
    func flush() throws {}
}

/// Puts a voice number on every line of the other side once a meeting has ended. With the setting off, or with no
/// embedder, nothing runs.
@MainActor @Observable
final class MeetingVoices {
    private(set) var status: VoiceStatus = .idle
    private(set) var endedCount = 0
    /// The meeting `status` is about; nil when it is not tied to one.
    var statusMeetingID: String?

    @ObservationIgnored let embedder: () -> VoiceEmbedding?
    @ObservationIgnored let audio: ThemAudioSource
    @ObservationIgnored let store: VoiceStore
    @ObservationIgnored private let isEnabled: () -> Bool
    @ObservationIgnored private let lazy: LazyEmbedder
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var started: Set<String> = []

    init(embedder: @escaping () -> VoiceEmbedding?, audio: ThemAudioSource,
         isEnabled: @escaping () -> Bool, store: VoiceStore) {
        self.embedder = embedder
        self.audio = audio
        self.isEnabled = isEnabled
        self.store = store
        self.lazy = LazyEmbedder(make: embedder)
    }

    /// Called when a `them` line becomes final during the meeting: makes its prints now if the audio allows.
    func lineFinalized(_ line: VoiceLine) {
        guard isEnabled(), !started.contains(line.id), store.prints(lineID: line.id) == nil else { return }
        started.insert(line.id)
        let previous = tail
        tail = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if let prints = try? await self.makePrints(for: line, allowPartial: false) {
                try? self.store.setPrints(prints, lineID: line.id)
            } else {
                self.started.remove(line.id)
            }
        }
    }

    /// Called when the meeting has ended and its transcript is final: makes any missing prints, groups, writes the speaker numbers.
    func meetingEnded() async {
        endedCount += 1
        await tail?.value
        started = []
        let lines = store.themLines()
        guard isEnabled(), !lines.isEmpty, await lazy.isPresent() else { return }
        status = .working
        do {
            var all: [LinePrints] = []
            var unreadable = 0
            for line in lines {
                if let have = store.prints(lineID: line.id) {
                    all.append(LinePrints(line: line, prints: have))
                    continue
                }
                // A window past the end of the audio is left out; a line with no readable audio counts as unprinted.
                guard let made = try await makePrints(for: line, allowPartial: true) else {
                    unreadable += 1
                    all.append(LinePrints(line: line, prints: []))
                    continue
                }
                try store.setPrints(made, lineID: line.id)
                all.append(LinePrints(line: line, prints: made))
            }
            if unreadable == lines.count { throw VoiceWorkError.audioUnavailable }
            let prints = all
            let grouping = await Task.detached { VoiceGrouping.group(prints) }.value
            for line in lines { try store.setSpeakerNumber(grouping.speakerOfLine[line.id], lineID: line.id) }
            try store.flush()
            status = .idle
        } catch {
            try? store.flush()
            status = .failed
        }
    }

    /// The prints of the line's windows, made off the main thread; nil when its audio cannot be read yet.
    /// With `allowPartial`, windows whose audio cannot be read are left out; the line is nil only if none could be read.
    private func makePrints(for line: VoiceLine, allowPartial: Bool) async throws -> [VoicePrint]? {
        let (audio, lazy) = (self.audio, self.lazy)
        return try await Task.detached {
            // A line with no window needs no embedder and no audio.
            let windows = VoiceWindows.plan(lines: [line])
            if windows.isEmpty { return [] }
            // Without an embedder the audio is not even opened.
            guard let embedder = lazy.get() else { return nil }
            var prints: [VoicePrint] = []
            for window in windows {
                guard let samples = audio.samples(startMs: window.startMs, endMs: window.endMs) else {
                    if allowPartial { continue }
                    return nil
                }
                prints.append(try embedder.embed(samples: samples))
            }
            return prints.isEmpty ? nil : prints
        }.value
    }
}

private enum VoiceWorkError: Error { case audioUnavailable }

/// The embedder, made on first use and only once, whichever thread asks.
private final class LazyEmbedder: @unchecked Sendable {
    private let make: () -> VoiceEmbedding?
    private let lock = NSLock()
    private var made = false
    private var embedder: VoiceEmbedding?

    init(make: @escaping () -> VoiceEmbedding?) { self.make = make }

    func get() -> VoiceEmbedding? {
        lock.lock()
        defer { lock.unlock() }
        if !made {
            made = true
            embedder = make()
        }
        return embedder
    }

    /// Whether there is an embedder (making it if need be), asked off the main thread.
    func isPresent() async -> Bool {
        await Task.detached { self.get() != nil }.value
    }
}

/// The store of the meeting being recorded, over the Meetings window's model.
@MainActor
final class MeetingVoiceStore: VoiceStore {
    private let meetings: MeetingsModel
    /// The meeting the voice work is on.
    var meetingID: String?
    private var dirty = false

    init(meetings: MeetingsModel) { self.meetings = meetings }

    private var record: MeetingRecord? { meetings.records.first { $0.id == meetingID } }

    func themLines() -> [VoiceLine] {
        (record?.lines ?? []).filter { $0.track == .them }.map { VoiceLine(id: $0.id, startMs: $0.startMs, endMs: $0.endMs) }
    }

    func prints(lineID: String) -> [VoicePrint]? {
        record?.lines.first { $0.id == lineID }?.prints
    }

    func setPrints(_ prints: [VoicePrint], lineID: String) throws {
        try change(lineID) { $0.prints = prints }
        dirty = true
    }

    func setSpeakerNumber(_ number: Int?, lineID: String) throws {
        try change(lineID) { $0.speakerNumber = number }
        dirty = true
    }

    /// Writes the meeting once, after a run of changes.
    func flush() throws {
        guard dirty, let record else { return }
        dirty = false
        meetings.upsert(record, keepingVoices: false)
    }

    private func change(_ lineID: String, _ edit: (inout TranscriptLine) -> Void) throws {
        guard var record, let index = record.lines.firstIndex(where: { $0.id == lineID }) else { return }
        edit(&record.lines[index])
        meetings.upsert(record, persist: false, keepingVoices: false)
    }
}
