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
