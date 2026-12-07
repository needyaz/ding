import Foundation

/// When Ding asks the user to check who spoke after a meeting.
public enum CheckWhoSpoke: String, CaseIterable, Equatable, Sendable {
    case off, onlyWhenUnsure, afterEveryMeeting

    public var title: String {
        switch self {
        case .off: "Off"
        case .onlyWhenUnsure: "Only when unsure"
        case .afterEveryMeeting: "After every meeting"
        }
    }
}

public enum SpeakerEdits {
    /// The user picked or typed a name. Trimmed; an empty name changes nothing.
    public static func name(_ speakerID: String, as name: String, in speakers: [MeetingSpeaker]) -> [MeetingSpeaker] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = speakers.firstIndex(where: { $0.id == speakerID }),
              !speakers[index].isMe else { return speakers }
        return set(index, to: name, in: speakers)
    }

    /// Confirms the shown guess: "Sam?" becomes "Sam", user set. A speaker that is not a guess is unchanged.
    public static func confirm(_ speakerID: String, in speakers: [MeetingSpeaker]) -> [MeetingSpeaker] {
        guard let index = speakers.firstIndex(where: { $0.id == speakerID }), speakers[index].isGuess,
              !speakers[index].isMe, let name = speakers[index].name else { return speakers }
        return set(index, to: name, in: speakers)
    }

    private static func set(_ index: Int, to name: String, in speakers: [MeetingSpeaker]) -> [MeetingSpeaker] {
        var result = speakers
        if let other = result.indices.first(where: {
            $0 != index && !result[$0].isMe && result[$0].name?.lowercased() == name.lowercased()
        }) {
            result[other].isUserSet = true
            result[other].isGuess = false
            result.remove(at: index)
            return result
        }
        result[index].name = name
        result[index].number = nil
        result[index].isGuess = false
        result[index].isUserSet = true
        return result
    }

    /// All lines of `from` move to `into`; `from` disappears from the speakers. Neither may be `isMe`.
    public static func merge(_ from: String, into: String,
                             lines: [TranscriptLine], speakers: [MeetingSpeaker])
        -> (lines: [TranscriptLine], speakers: [MeetingSpeaker]) {
        guard from != into, let f = speakers.first(where: { $0.id == from }),
              let t = speakers.firstIndex(where: { $0.id == into }),
              !f.isMe, !speakers[t].isMe else { return (lines, speakers) }
        var result = speakers
        if f.isUserSet, !result[t].isUserSet {
            result[t].name = f.name
            result[t].number = nil
            result[t].isGuess = false
            result[t].isUserSet = true
        }
        result.removeAll { $0.id == from }
        var moved = lines
        for i in moved.indices where moved[i].speakerID == from { moved[i].speakerID = into }
        return (moved, result)
    }

    /// The lines of `speakerID` from the line at `lineIndex` to the end of `lines` get a new speaker,
    /// "Speaker n" with n one more than the largest number in use. Nothing happens for "You" or an index
    /// whose line is not this speaker's.
    public static func split(_ speakerID: String, atLine lineIndex: Int,
                             lines: [TranscriptLine], speakers: [MeetingSpeaker])
        -> (lines: [TranscriptLine], speakers: [MeetingSpeaker]) {
        guard let speaker = speakers.first(where: { $0.id == speakerID }), !speaker.isMe,
              lines.indices.contains(lineIndex), lines[lineIndex].speakerID == speakerID else { return (lines, speakers) }
        var n = (speakers.compactMap(\.number).max() ?? 0) + 1
        while speakers.contains(where: { $0.id == String(n) }) { n += 1 }
        let id = String(n)
        var moved = lines
        for i in moved.indices where i >= lineIndex && moved[i].speakerID == speakerID {
            moved[i].speakerID = id
        }
        var result = speakers
        if !moved.contains(where: { $0.speakerID == speakerID }) { result.removeAll { $0.id == speakerID } }
        return (moved, result + [.voice(id: id, number: n)])
    }

    /// The names offered in the pick menu, in this order, without repeats (compared in lower case):
    /// invitees not already the name of another speaker here, then `known` names, then nothing else.
    public static func pickChoices(invitees: [Invitee], speakers: [MeetingSpeaker],
                                   for speakerID: String, known: [String]) -> [String] {
        let taken = Set(speakers.filter { $0.id != speakerID }.compactMap { $0.name?.lowercased() })
        var seen = Set<String>()
        var result: [String] = []
        for name in invitees.map(\.name).filter({ !taken.contains($0.lowercased()) }) + known {
            if seen.insert(name.lowercased()).inserted { result.append(name) }
        }
        return result
    }
}

public struct CheckRow: Equatable, Sendable, Identifiable {
    /// The speakerID.
    public var id: String
    public var label: String
    public var sample: String
    /// True for a "Name?" guess, false for "Speaker n".
    public var canConfirm: Bool

    public init(id: String, label: String, sample: String, canConfirm: Bool) {
        self.id = id
        self.label = label
        self.sample = sample
        self.canConfirm = canConfirm
    }
}

public enum CheckNotice {
    /// Whether to notify.
    public static func decide(setting: CheckWhoSpoke, speakers: [MeetingSpeaker]) -> Bool {
        switch setting {
        case .off: false
        case .afterEveryMeeting: speakers.contains { !$0.isMe }
        case .onlyWhenUnsure: speakers.contains { $0.needsCheck }
        }
    }

    public static func title(meetingTitle: String) -> String { "Check who spoke in \(meetingTitle)" }

    private static let sampleLimit = 120

    /// The sheet's rows: the speakers with `needsCheck`, each with its longest line cut to 120 characters
    /// (an ellipsis "…" replaces the cut part), in order of first appearance.
    public static func rows(speakers: [MeetingSpeaker], lines: [TranscriptLine]) -> [CheckRow] {
        var order: [String] = []
        for line in lines where !order.contains(line.speakerID) { order.append(line.speakerID) }
        let unsure = speakers.filter(\.needsCheck)
        let sorted = unsure.sorted { a, b in
            (order.firstIndex(of: a.id) ?? Int.max) < (order.firstIndex(of: b.id) ?? Int.max)
        }
        return sorted.map { speaker in
            var longest = ""
            for line in lines where line.speakerID == speaker.id && line.text.count > longest.count { longest = line.text }
            let sample = longest.count > sampleLimit ? String(longest.prefix(sampleLimit - 1)) + "…" : longest
            return CheckRow(id: speaker.id, label: speaker.label, sample: sample, canConfirm: speaker.isGuess && speaker.name != nil)
        }
    }
}
