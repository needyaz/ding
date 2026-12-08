import Foundation
import DingCore

/// Keeps each recorded meeting on this Mac as one `meeting.json` in its own folder, root/Meetings/<id>: the
/// folder the recorder worked in. With no root nothing is saved.
final class MeetingStore {
    private let root: URL?

    init(root: URL?) { self.root = root }

    private func folder(_ id: String) -> URL? {
        root?.appendingPathComponent("Meetings", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    func save(_ m: MeetingRecord) throws {
        guard let folder = folder(m.id) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(m).write(to: folder.appendingPathComponent("meeting.json"), options: .atomic)
    }

    /// Removes the meeting's folder; with no root nothing happens.
    func delete(_ id: String) throws {
        guard let folder = folder(id), FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// Replaces the speakers and lines of a stored meeting, keeping the rest of it. Returns false when the meeting
    /// is not stored or could not be written.
    @discardableResult
    func saveSpeakers(meetingID: String, speakers: [MeetingSpeaker], lines: [TranscriptLine]) -> Bool {
        guard let folder = folder(meetingID),
              let data = try? Data(contentsOf: folder.appendingPathComponent("meeting.json")),
              var m = try? JSONDecoder().decode(MeetingRecord.self, from: data) else { return false }
        m.speakers = speakers
        m.lines = lines
        return (try? save(m)) != nil
    }

    /// The distinct names of user-set speakers across stored meetings, most recent meeting first.
    func knownNames() -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for m in load().sorted(by: { $0.start > $1.start }) {
            for name in (m.speakers ?? []).filter(\.isUserSet).compactMap(\.name) where seen.insert(name.lowercased()).inserted {
                names.append(name)
            }
        }
        return names
    }

    /// Every readable meeting, in no particular order; a file that cannot be read is skipped.
    func load() -> [MeetingRecord] {
        guard let root else { return [] }
        let meetings = root.appendingPathComponent("Meetings", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: meetings, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("meeting.json")) else { return nil }
            return try? JSONDecoder().decode(MeetingRecord.self, from: data)
        }
    }
}
