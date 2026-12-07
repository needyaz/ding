import Foundation
import Observation
import DingCore

/// The recorded meetings the Meetings window shows, newest first, and which one is selected.
@MainActor @Observable
final class MeetingsModel {
    private(set) var records: [MeetingRecord] = []
    var selectedID: String?
    @ObservationIgnored private let store: MeetingStore

    init(store: MeetingStore) {
        self.store = store
        reload()
    }

    func reload() {
        records = store.load().sorted { $0.start > $1.start }
    }

    /// Replaces or adds the meeting by id and, unless `persist` is false, saves it. Lines that come without voice
    /// prints or a speaker number keep the ones the stored line has, unless `keepingVoices` is false.
    func upsert(_ m: MeetingRecord, persist: Bool = true, keepingVoices: Bool = true) {
        var m = m
        let index = records.firstIndex(where: { $0.id == m.id })
        if keepingVoices, let index {
            let old = Dictionary(records[index].lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in m.lines.indices {
                guard let before = old[m.lines[i].id] else { continue }
                if m.lines[i].prints == nil { m.lines[i].prints = before.prints }
                if m.lines[i].speakerNumber == nil { m.lines[i].speakerNumber = before.speakerNumber }
            }
        }
        if persist { try? store.save(m) }
        if let index {
            records[index] = m
        } else {
            records.append(m)
        }
        records.sort { $0.start > $1.start }
    }

    func content(recordingID: String? = nil,
                 dateFormatter: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }) -> MeetingsWindowContent {
        MeetingsWindowContent.make(meetings: records, recordingID: recordingID, selectedID: selectedID,
                                   dateFormatter: dateFormatter)
    }
}
