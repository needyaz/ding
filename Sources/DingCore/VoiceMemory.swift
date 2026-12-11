import Foundation

// Remembered voices: numbers only (voice prints), never audio. Pure, no file access.

extension VoicePrint {
    /// The same cosine measure as `cosine(to:)`; 0 when either print is empty, all zero or the lengths differ.
    public func similarity(to other: VoicePrint) -> Double {
        guard !values.isEmpty else { return 0 }
        return cosine(to: other)
    }

    /// The weighted mean of the raw values; nil for no parts or a total weight of 0. Parts of another length than
    /// the first are left out.
    public static func average(_ parts: [(print: VoicePrint, weight: Int)]) -> VoicePrint? {
        guard let first = parts.first else { return nil }
        let count = first.print.values.count
        var sum = [Double](repeating: 0, count: count)
        var total = 0.0
        for part in parts where part.print.values.count == count && part.weight > 0 {
            let w = Double(part.weight)
            total += w
            for i in 0..<count { sum[i] += Double(part.print.values[i]) * w }
        }
        guard total > 0 else { return nil }
        return VoicePrint(values: sum.map { Float($0 / total) })
    }
}

public enum VoiceMemory {
    public static let linkThreshold: Double = VoiceNamingThresholds.remembered
    public static let unknownLifetimeDays = 90

    /// At the threshold, up to the rounding of the stored Float values.
    public static func links(_ similarity: Double) -> Bool { similarity >= linkThreshold - 1e-6 }
}

public struct RememberedVoice: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// nil for an unknown voice.
    public var name: String?
    public var print: VoicePrint
    /// Lines the print is the average of, at least 1.
    public var lineCount: Int
    /// Transcript meeting ids it is linked to, no duplicates, in the order added.
    public var meetingIDs: [String]
    /// The end of the latest linked meeting.
    public var lastMeetingEnd: Date
    /// One line this voice said, for the Voices tab.
    public var sample: String?
    public var isNamed: Bool { name != nil }

    public init(id: UUID = UUID(), name: String?, print: VoicePrint, lineCount: Int, meetingIDs: [String],
                lastMeetingEnd: Date, sample: String? = nil) {
        self.id = id
        self.name = name
        self.print = print
        self.lineCount = lineCount
        self.meetingIDs = meetingIDs
        self.lastMeetingEnd = lastMeetingEnd
        self.sample = sample
    }
}

public struct VoiceKinds: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let named = VoiceKinds(rawValue: 1)
    public static let unknown = VoiceKinds(rawValue: 2)
    public static let all: VoiceKinds = [.named, .unknown]
}

public struct VoicePair: Equatable, Sendable {
    public let first: UUID
    public let second: UUID
    public let similarity: Double
}

public struct VoiceLibrary: Codable, Equatable, Sendable {
    /// In the order added.
    public private(set) var voices: [RememberedVoice]

    public init(voices: [RememberedVoice] = []) { self.voices = voices }

    /// The same voices in the same order; the ids, made fresh for every new voice, do not count.
    public static func == (lhs: VoiceLibrary, rhs: VoiceLibrary) -> Bool {
        lhs.voices.count == rhs.voices.count && zip(lhs.voices, rhs.voices).allSatisfy { a, b in
            var b = b
            b.id = a.id
            return a == b
        }
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private func namedIndex(_ name: String, excluding: UUID? = nil) -> Int? {
        let wanted = Self.key(name)
        return voices.firstIndex { $0.id != excluding && $0.name.map(Self.key) == wanted }
    }

    /// The most similar voice of the kinds, the earliest on a tie; nil when none.
    public func bestMatch(for print: VoicePrint, among kinds: VoiceKinds) -> (voice: RememberedVoice, similarity: Double)? {
        var best: (voice: RememberedVoice, similarity: Double)?
        for voice in voices {
            guard kinds.contains(voice.isNamed ? .named : .unknown) else { continue }
            let s = print.similarity(to: voice.print)
            if best == nil || s > best!.similarity { best = (voice, s) }
        }
        return best
    }

    @discardableResult
    public mutating func rememberNamed(name: String, print: VoicePrint, lineCount: Int, meetingID: String,
                                       meetingEnd: Date, sample: String?) -> RememberedVoice {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = namedIndex(name) {
            link(i, print: print, lineCount: lineCount, meetingID: meetingID, meetingEnd: meetingEnd, sample: sample)
            return voices[i]
        }
        return add(name: name, print: print, lineCount: lineCount, meetingID: meetingID, meetingEnd: meetingEnd, sample: sample)
    }

    @discardableResult
    public mutating func rememberUnknown(print: VoicePrint, lineCount: Int, meetingID: String,
                                         meetingEnd: Date, sample: String?) -> RememberedVoice {
        if let match = bestMatch(for: print, among: .unknown), VoiceMemory.links(match.similarity),
           let i = voices.firstIndex(where: { $0.id == match.voice.id }) {
            link(i, print: print, lineCount: lineCount, meetingID: meetingID, meetingEnd: meetingEnd, sample: sample)
            return voices[i]
        }
        return add(name: nil, print: print, lineCount: lineCount, meetingID: meetingID, meetingEnd: meetingEnd, sample: sample)
    }

    private mutating func add(name: String?, print: VoicePrint, lineCount: Int, meetingID: String,
                              meetingEnd: Date, sample: String?) -> RememberedVoice {
        let voice = RememberedVoice(name: name, print: print, lineCount: max(1, lineCount), meetingIDs: [meetingID],
                                    lastMeetingEnd: meetingEnd, sample: sample)
        voices.append(voice)
        return voice
    }

    private mutating func link(_ i: Int, print: VoicePrint, lineCount: Int, meetingID: String,
                               meetingEnd: Date, sample: String?) {
        let added = max(1, lineCount)
        let old = voices[i]
        if let mean = VoicePrint.average([(old.print, old.lineCount), (print, added)]) { voices[i].print = mean }
        voices[i].lineCount = old.lineCount + added
        if !old.meetingIDs.contains(meetingID) { voices[i].meetingIDs.append(meetingID) }
        voices[i].lastMeetingEnd = max(old.lastMeetingEnd, meetingEnd)
        if old.sample == nil { voices[i].sample = sample }
    }

    /// Names an unknown voice, or renames a named one; when another voice already has the name, folds into it.
    /// Returns every meeting id the resulting voice is linked to; a blank name changes nothing and returns [].
    @discardableResult
    public mutating func name(_ id: UUID, as name: String) -> [String] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = voices.firstIndex(where: { $0.id == id }) else { return [] }
        if let other = namedIndex(name, excluding: id) {
            let target = voices[other].id
            merge(id, into: target)
            return voices.first { $0.id == target }?.meetingIDs ?? []
        }
        voices[i].name = name
        return voices[i].meetingIDs
    }

    public mutating func merge(_ from: UUID, into: UUID) {
        guard from != into, let f = voices.firstIndex(where: { $0.id == from }),
              let t = voices.firstIndex(where: { $0.id == into }) else { return }
        let source = voices[f], target = voices[t]
        if let mean = VoicePrint.average([(target.print, target.lineCount), (source.print, source.lineCount)]) {
            voices[t].print = mean
        }
        voices[t].lineCount = target.lineCount + source.lineCount
        for id in source.meetingIDs where !voices[t].meetingIDs.contains(id) { voices[t].meetingIDs.append(id) }
        voices[t].lastMeetingEnd = max(target.lastMeetingEnd, source.lastMeetingEnd)
        if target.name == nil { voices[t].name = source.name }
        if target.sample == nil { voices[t].sample = source.sample }
        voices.remove(at: f)
    }

    public mutating func delete(_ id: UUID) { voices.removeAll { $0.id == id } }

    public mutating func forgetUnknown() { voices.removeAll { !$0.isNamed } }

    public mutating func forgetAll() { voices = [] }

    /// Removes unknown voices linked to one meeting that ended more than 90 days before `now`.
    public mutating func expire(now: Date) {
        let limit = Double(VoiceMemory.unknownLifetimeDays) * 86_400
        voices.removeAll { !$0.isNamed && $0.meetingIDs.count <= 1 && now.timeIntervalSince($0.lastMeetingEnd) > limit }
    }

    /// Every pair that links, once each, highest first.
    public func similarPairs() -> [VoicePair] {
        var pairs: [VoicePair] = []
        for a in voices.indices {
            for b in voices.indices where b > a {
                let s = voices[a].print.similarity(to: voices[b].print)
                if VoiceMemory.links(s) { pairs.append(VoicePair(first: voices[a].id, second: voices[b].id, similarity: s)) }
            }
        }
        return pairs.enumerated().sorted { x, y in
            x.element.similarity != y.element.similarity ? x.element.similarity > y.element.similarity : x.offset < y.offset
        }.map(\.element)
    }
}

public enum VoiceMemoryText {
    public static let explanation = "Ding keeps a voice print, a list of numbers made from how a voice sounds, for each person. Voice prints stay on this Mac, are never sent anywhere, and are not audio. You can delete them at any time in Settings, Voices."

    public static func updatedNotice(name: String, meetings: Int) -> String? {
        guard meetings > 0 else { return nil }
        return "\(name): updated in \(meetings) past \(meetings == 1 ? "meeting" : "meetings")"
    }

    public static func meetingCount(_ n: Int) -> String { "\(n) \(n == 1 ? "meeting" : "meetings")" }

    public static func forgetPrompt(count: Int) -> String {
        "Forget \(count) \(count == 1 ? "voice" : "voices")? This cannot be undone."
    }

    public static let emptyList = "No voices are remembered."
}
