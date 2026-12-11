import Foundation

/// What one look at a Zoom or Teams call window showed.
public struct CallWindowSnapshot: Equatable, Hashable, Sendable, Codable {
    /// The participants' display names.
    public var participants: [String]
    /// The participant highlighted as speaking, if any.
    public var speaking: String?
    /// The participant the window marks as the user.
    public var ownName: String?

    public init(participants: [String], speaking: String? = nil, ownName: String? = nil) {
        self.participants = participants
        self.speaking = speaking
        self.ownName = ownName
    }
}

/// A snapshot with the time it was taken, on the same clock as `TranscriptLine.startMs`.
public struct CallReading: Equatable, Hashable, Sendable, Codable {
    public var atMs: Int
    public var window: CallWindowSnapshot

    public init(atMs: Int, window: CallWindowSnapshot) {
        self.atMs = atMs
        self.window = window
    }
}

/// Names the voices of the other side from who the call window highlighted while each spoke.
public enum CallNaming {
    /// The participant for each voice (the speakerID of its lines) that leads clearly: highlighted in more than half of
    /// the readings taken while the voice spoke, and at least twice as often as the next one. The user's own name is
    /// never given, whether the window marks it or `myName` says it; a voice with no clear leader is left out.
    public static func names(lines: [TranscriptLine], readings: [CallReading], myName: String? = nil) -> [String: String] {
        var own = Set(readings.compactMap { $0.window.ownName?.lowercased() })
        if let mine = myName?.trimmingCharacters(in: .whitespacesAndNewlines), !mine.isEmpty { own.insert(mine.lowercased()) }
        var byVoice: [String: [TranscriptLine]] = [:]
        for line in lines where line.track == .them { byVoice[line.speakerID, default: []].append(line) }
        var result: [String: String] = [:]
        for (voice, voiceLines) in byVoice {
            let counted = readings.filter { reading in
                voiceLines.contains { $0.startMs <= reading.atMs && reading.atMs <= $0.endMs }
            }
            var counts: [String: (name: String, count: Int)] = [:]
            for reading in counted {
                guard let name = reading.window.speaking?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty else { continue }
                counts[name.lowercased(), default: (name, 0)].count += 1
            }
            let ranked = counts.values.sorted { $0.count > $1.count }
            guard let leader = ranked.first, leader.count * 2 > counted.count,
                  leader.count >= 2 * (ranked.dropFirst().first?.count ?? 0),
                  !own.contains(leader.name.lowercased()) else { continue }
            result[voice] = leader.name
        }
        return result
    }
}
