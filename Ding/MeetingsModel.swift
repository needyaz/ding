import Foundation
import Observation
import DingCore

/// The recorded meetings the Meetings window shows, newest first, and which one is selected.
@MainActor @Observable
final class MeetingsModel {
    private(set) var records: [MeetingRecord] = []
    var selectedID: String?
    /// The remembered named voice each voice number of a meeting's lines resembles; set by the app, so saving a
    /// meeting's derived speakers keeps the names the voice memory gives.
    @ObservationIgnored var rememberedMatches: (([TranscriptLine]) -> [Int: RememberedMatch])?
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
                if m.lines[i].explicitSpeakerID == nil { m.lines[i].explicitSpeakerID = before.explicitSpeakerID }
            }
            if m.speakers == nil { m.speakers = records[index].speakers }
            if m.callReadings == nil { m.callReadings = records[index].callReadings }
            if m.myName == nil { m.myName = records[index].myName }
        }
        if persist { try? store.save(m) }
        if let index {
            records[index] = m
        } else {
            records.append(m)
        }
        records.sort { $0.start > $1.start }
    }

    /// Removes the meeting from memory and disk. If it was selected, the next meeting in the list is, or none.
    func delete(meetingID: String) {
        guard let index = records.firstIndex(where: { $0.id == meetingID }) else { return }
        try? store.delete(meetingID)
        records.remove(at: index)
        if selectedID == meetingID {
            selectedID = index < records.count ? records[index].id : nil
        }
    }

    /// Keeps the result of a speaker edit in the meeting, in memory and on disk.
    func saveSpeakers(meetingID: String, speakers: [MeetingSpeaker], lines: [TranscriptLine]) {
        guard let index = records.firstIndex(where: { $0.id == meetingID }) else { return }
        records[index].speakers = speakers
        records[index].lines = lines
        if !store.saveSpeakers(meetingID: meetingID, speakers: speakers, lines: lines) {
            try? store.save(records[index])
        }
    }

    /// The distinct names of user-set speakers across the meetings, most recent first; read from memory, not disk.
    func knownNames() -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for m in records {
            for name in (m.speakers ?? []).filter(\.isUserSet).compactMap(\.name) where seen.insert(name.lowercased()).inserted {
                names.append(name)
            }
        }
        return names
    }

    func content(recordingID: String? = nil,
                 dateFormatter: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }) -> MeetingsWindowContent {
        MeetingsWindowContent.make(meetings: records, recordingID: recordingID, selectedID: selectedID,
                                   dateFormatter: dateFormatter)
    }
}

extension MeetingsModel: MeetingVoiceAccess {
    func voices(inMeeting id: String) -> [MeetingVoiceSummary] {
        guard let record = records.first(where: { $0.id == id }) else { return [] }
        let userNamed = Set((record.speakers ?? []).filter(\.isUserSet).map(\.id))
        var order: [String] = []
        var groups: [String: [TranscriptLine]] = [:]
        for line in record.lines where line.track == .them {
            if groups[line.speakerID] == nil { order.append(line.speakerID) }
            groups[line.speakerID, default: []].append(line)
        }
        return order.compactMap { voiceID in
            let lines = groups[voiceID] ?? []
            let prints = lines.flatMap { $0.prints ?? [] }
            guard let print = VoicePrint.average(prints.map { ($0, 1) }) else { return nil }
            return MeetingVoiceSummary(voiceID: voiceID, isUserNamed: userNamed.contains(voiceID), print: print,
                                       lineCount: lines.filter { !($0.prints ?? []).isEmpty }.count,
                                       sample: lines.first?.text, meetingEnd: record.end)
        }
    }

    func setLabel(meetingID: String, voiceID: String, name: String) {
        guard let record = records.first(where: { $0.id == meetingID }) else { return }
        let speakers = record.speakers ?? MeetingSpeaker.derive(lines: record.lines, invitees: record.invitees,
                                                                remembered: rememberedMatches?(record.lines) ?? [:])
        applySpeakerEdit(SpeakerEdits.name(voiceID, as: name, in: speakers), from: voiceID, name: name, meetingID: meetingID)
    }

    func meetingEnd(_ id: String) -> Date? {
        records.first { $0.id == id }?.end
    }

    /// Stores an edit's speakers; when the edited speaker was merged into one that already had the name, its lines follow.
    func applySpeakerEdit(_ edited: [MeetingSpeaker], from speakerID: String, name: String, meetingID: String) {
        guard let record = records.first(where: { $0.id == meetingID }) else { return }
        var lines = record.lines
        if !edited.contains(where: { $0.id == speakerID }),
           let target = edited.first(where: { !$0.isMe && $0.name?.lowercased() == name.lowercased() }) {
            for i in lines.indices where lines[i].speakerID == speakerID { lines[i].speakerID = target.id }
        }
        saveSpeakers(meetingID: meetingID, speakers: edited, lines: lines)
    }
}
