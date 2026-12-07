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

    /// Replaces or adds the meeting by id and, unless `persist` is false, saves it.
    func upsert(_ m: MeetingRecord, persist: Bool = true) {
        if persist { try? store.save(m) }
        if let index = records.firstIndex(where: { $0.id == m.id }) {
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
