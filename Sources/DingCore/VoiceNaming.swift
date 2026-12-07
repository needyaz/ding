import Foundation

public enum VoiceNamingThresholds {
    /// Similarity at or above: a sure name.
    public static let remembered = 0.70
    /// Similarity from here up to (not including) the sure threshold: "Name?".
    public static let maybeRemembered = 0.55
}

public enum VoiceLabelSource: Int, Equatable, Sendable {
    case userSet = 1, rememberedSure, introduced, lastOneLeft, rememberedMaybe, anonymous
}

public struct VoiceLabel: Equatable, Sendable {
    public var voice: Int
    /// nil for "Speaker n".
    public var name: String?
    public var isGuess: Bool
    public var source: VoiceLabelSource
    public var text: String

    public init(voice: Int, name: String?, isGuess: Bool, source: VoiceLabelSource, text: String) {
        self.voice = voice
        self.name = name
        self.isGuess = isGuess
        self.source = source
        self.text = text
    }
}

/// A remembered named voice this voice resembles; empty input until remembered voices exist.
public struct RememberedMatch: Equatable, Sendable {
    public var name: String
    public var similarity: Double

    public init(name: String, similarity: Double) {
        self.name = name
        self.similarity = similarity
    }
}

public struct VoiceEvidence: Equatable, Sendable {
    public var voice: Int
    /// The texts of this voice's lines, in order.
    public var lines: [String]
    public var userSetName: String?
    public var remembered: RememberedMatch?

    public init(voice: Int, lines: [String], userSetName: String? = nil, remembered: RememberedMatch? = nil) {
        self.voice = voice
        self.lines = lines
        self.userSetName = userSetName
        self.remembered = remembered
    }
}

public enum SelfIntroduction {
    public static let shortForms: [String: [String]] = [
        "bob": ["robert"], "rob": ["robert"], "bobby": ["robert"], "robbie": ["robert"],
        "bill": ["william"], "will": ["william"], "billy": ["william"],
        "liz": ["elizabeth"], "beth": ["elizabeth"], "lizzie": ["elizabeth"],
        "mike": ["michael"], "jim": ["james"], "jimmy": ["james"], "jon": ["jonathan"],
        "dave": ["david"], "dan": ["daniel"], "danny": ["daniel"], "tom": ["thomas"], "tommy": ["thomas"],
        "chris": ["christopher", "christine", "christina"], "kate": ["katherine", "catherine"],
        "kathy": ["katherine", "catherine"], "katie": ["katherine", "catherine"],
        "alex": ["alexander", "alexandra"], "sam": ["samuel", "samantha"], "joe": ["joseph"],
        "ben": ["benjamin"], "matt": ["matthew"], "nick": ["nicholas"], "tony": ["anthony"],
        "steve": ["steven", "stephen"], "andy": ["andrew"], "drew": ["andrew"], "pat": ["patrick", "patricia"],
        "sue": ["susan"], "jen": ["jennifer"], "jenny": ["jennifer"], "becky": ["rebecca"],
        "abby": ["abigail"], "ed": ["edward"], "ted": ["edward", "theodore"], "ricky": ["richard"],
        "rick": ["richard"], "dick": ["richard"], "peggy": ["margaret"], "maggie": ["margaret"],
    ]

    /// Words that are not a name, so "I'm running late" and "it's fine" introduce nobody.
    private static let ordinaryWords: Set<String> = [
        "a", "an", "the", "fine", "good", "late", "running", "not", "so", "just", "here", "there", "ok", "okay",
        "sorry", "back", "going", "now", "very", "really", "great", "well", "done", "ready", "right", "wrong",
        "sure", "true", "new", "old", "on", "in", "at", "to", "for", "with", "about", "it", "that", "this",
        "what", "how", "too", "also", "still", "all", "no", "yes", "one", "two", "three", "me", "you", "we",
        "they", "he", "she", "is", "are", "was", "be", "been", "and", "or", "but", "if", "of", "my", "your",
        "our", "his", "her", "their", "something", "nothing", "everyone", "everybody", "happy", "glad",
        "free", "busy", "tired", "confused", "lost", "able", "unable", "trying", "looking", "thinking",
        "over", "up", "down", "out", "off", "again", "already", "next", "first", "last", "muted", "frozen",
        "same", "nobody", "anyone", "anybody", "someone", "somebody", "today", "tomorrow", "yesterday",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february",
        "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "morning", "afternoon", "evening", "tonight", "noon", "time", "time's", "time’s", "yeah",
        "working", "interesting", "unmuted", "dropping", "breaking", "gone", "stuck", "live", "online",
        "sad", "huge", "angry", "mad", "cold", "hot", "warm", "wet", "dry", "dead", "alive", "big", "small", "tiny",
        "long", "short", "high", "low", "bad", "worse", "worst", "better", "best", "nice", "cool", "awesome",
        "perfect", "amazing", "crazy", "weird", "strange", "scary", "boring", "funny", "hard", "easy", "simple",
        "difficult", "real", "possible", "impossible", "important", "serious", "worried", "nervous", "excited",
        "upset", "annoyed", "hungry", "thirsty", "sick", "ill", "bored", "dark", "bright", "quiet", "loud", "slow",
        "fast", "early", "close", "far", "near", "open", "closed", "available", "around", "away", "inside", "outside",
        "above", "below", "under", "between", "through", "during", "after", "before", "since", "until", "while",
        "because", "though", "although", "once", "always", "never", "sometimes", "often", "usually", "maybe",
        "perhaps", "probably", "actually", "basically", "honestly", "totally", "pretty", "quite", "rather", "kind",
        "sort", "bit", "lot", "mess", "sweet", "lovely", "beautiful", "ugly", "gorgeous", "massive", "enormous",
        "stupid", "silly", "dumb", "smart", "clever", "soft", "loose", "tight", "empty", "full", "broken",
        "separate", "different", "similar", "expensive", "cheap", "fed", "drunk", "awake", "asleep", "sleepy", "calm",
        "proud", "scared", "afraid", "lonely", "jealous", "curious", "eager", "keen", "fond", "everything",
        "anything", "something", "stuff", "its", "mine", "yours", "ours", "theirs", "which", "who", "when", "where",
        "why", "some", "any", "every", "each", "other", "another", "such", "own", "much", "many", "few", "more",
        "less", "most", "least", "only", "even", "ever", "yet", "then", "than", "as", "by", "from", "into", "onto",
        "without", "within", "against", "toward", "towards", "again",
        "fun", "home", "wild", "tough", "awful", "fantastic", "sunny", "windy", "cloudy", "foggy", "alone", "crap",
        "dizzy", "grumpy", "swamped", "slammed", "lunch", "coffee", "sleep", "work",
    ]

    /// Endings that mark an ordinary word, with the shortest length that still leaves short names alone:
    /// "raining", "happiness", "exhausted", "dangerous", "creative", "readable", "reddish".
    private static let ordinarySuffixes: [(suffix: String, minLength: Int)] = [
        ("ing", 5), ("ness", 5), ("less", 5), ("ful", 5), ("ed", 8), ("ous", 6), ("ive", 6),
        ("able", 6), ("ible", 6), ("ish", 6),
    ]

    /// An ordinary word: listed, or ending in one of `ordinarySuffixes`.
    private static func isOrdinary(_ word: String) -> Bool {
        let lower = word.lowercased()
        if ordinaryWords.contains(lower) { return true }
        return ordinarySuffixes.contains { lower.count >= $0.minLength && lower.hasSuffix($0.suffix) }
    }

    private static let prefixes = ["this is ", "it's ", "it’s ", "i'm ", "i’m ", "i am ", "my name is "]

    public static func name(in line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("hi,") {
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        while let last = text.last, ".!,".contains(last) { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        var candidate: String?
        if let p = prefixes.first(where: { lower.hasPrefix($0) }) {
            candidate = String(text.dropFirst(p.count))
        } else if lower.hasSuffix(" here") {
            candidate = String(text.dropLast(5))
        }
        guard let candidate else { return nil }
        let words = candidate.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard (1...2).contains(words.count) else { return nil }
        for word in words {
            guard word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" }),
                  !isOrdinary(word) else { return nil }
        }
        return words.joined(separator: " ")
    }

    public static func match(_ name: String, among invitees: [Invitee]) -> Invitee? {
        let said = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !said.isEmpty else { return nil }
        func first(_ i: Invitee) -> String {
            i.name.lowercased().split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        }
        if let hit = invitees.first(where: { first($0) == said || $0.name.lowercased() == said }) { return hit }
        if let longs = shortForms[said], let hit = invitees.first(where: { longs.contains(first($0)) }) { return hit }
        return invitees.first { editDistanceAtMostOne(said, first($0)) }
    }

    private static func editDistanceAtMostOne(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > 1 { return false }
        var i = 0
        while i < x.count, i < y.count, x[i] == y[i] { i += 1 }
        if i == x.count || i == y.count { return abs(x.count - y.count) <= 1 }
        if x.count == y.count { return Array(x[(i + 1)...]) == Array(y[(i + 1)...]) }
        return x.count > y.count ? Array(x[(i + 1)...]) == Array(y[i...]) : Array(x[i...]) == Array(y[(i + 1)...])
    }
}

public enum VoiceNaming {
    public static func label(evidence: [VoiceEvidence], candidates: [Invitee]) -> [VoiceLabel] {
        var named: [Int: VoiceLabel] = [:]   // by index into evidence
        var taken = Set<String>()
        let order = evidence.indices.sorted { evidence[$0].voice < evidence[$1].voice }

        func give(_ i: Int, _ name: String, guess: Bool, _ source: VoiceLabelSource) {
            named[i] = VoiceLabel(voice: evidence[i].voice, name: name, isGuess: guess, source: source,
                                  text: guess ? name + "?" : name)
            taken.insert(name.lowercased())
        }

        for i in order {
            if let n = evidence[i].userSetName, !n.isEmpty { give(i, n, guess: false, .userSet) }
        }
        for i in order where named[i] == nil {
            if let r = evidence[i].remembered, r.similarity >= VoiceNamingThresholds.remembered, !r.name.isEmpty,
               !taken.contains(r.name.lowercased()) {
                give(i, r.name, guess: false, .rememberedSure)
            }
        }
        for i in order where named[i] == nil {
            guard let said = evidence[i].lines.lazy.compactMap({ SelfIntroduction.name(in: $0) }).first else { continue }
            let name = SelfIntroduction.match(said, among: candidates)?.name ?? capitalised(said)
            if !taken.contains(name.lowercased()) { give(i, name, guess: true, .introduced) }
        }
        let unnamed = order.filter { named[$0] == nil }
        let left = candidates.filter { !taken.contains($0.name.lowercased()) }
        if unnamed.count == 1, left.count == 1 {
            give(unnamed[0], left[0].name, guess: true, .lastOneLeft)
        }
        for i in order where named[i] == nil {
            if let r = evidence[i].remembered, r.similarity >= VoiceNamingThresholds.maybeRemembered,
               r.similarity < VoiceNamingThresholds.remembered, !r.name.isEmpty, !taken.contains(r.name.lowercased()) {
                give(i, r.name, guess: true, .rememberedMaybe)
            }
        }
        return evidence.indices.map { i in
            named[i] ?? VoiceLabel(voice: evidence[i].voice, name: nil, isGuess: false, source: .anonymous,
                                   text: SpeakerLabel.text(forNumber: evidence[i].voice))
        }
    }

    private static func capitalised(_ s: String) -> String {
        s.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    public static func speakerText(track: String, voice: Int?, labels: [VoiceLabel]) -> String {
        if track == "me" { return "You" }
        guard let voice else { return SpeakerLabel.text(forNumber: 1) }
        return labels.first { $0.voice == voice }?.text ?? SpeakerLabel.text(forNumber: voice)
    }
}

/// A speaker as shown for one meeting: the voice id the lines carry, the label and how it was decided.
public struct MeetingSpeaker: Equatable, Sendable, Identifiable, Codable {
    /// The speakerID the lines carry.
    public var id: String
    /// nil for "Speaker n".
    public var name: String?
    /// The n of "Speaker n" when there is no name.
    public var number: Int?
    /// True for "Name?".
    public var isGuess: Bool
    /// A name the user set or confirmed.
    public var isUserSet: Bool
    /// The microphone track: "You".
    public var isMe: Bool

    public init(id: String, name: String?, number: Int?, isGuess: Bool, isUserSet: Bool, isMe: Bool) {
        self.id = id
        self.name = name
        self.number = number
        self.isGuess = isGuess
        self.isUserSet = isUserSet
        self.isMe = isMe
    }

    /// From a shown label: "You", "Speaker n", or a name with its guess "?" taken off.
    public init(text: String, isGuess: Bool) {
        var number: Int?
        var name: String?
        if text == "You" {
            self.init(id: "", name: nil, number: nil, isGuess: isGuess, isUserSet: false, isMe: true)
            return
        }
        if text.hasPrefix("Speaker "), let n = Int(text.dropFirst(8)) {
            number = n
        } else {
            name = isGuess && text.hasSuffix("?") ? String(text.dropLast()) : text
        }
        self.init(id: "", name: name, number: number, isGuess: isGuess, isUserSet: false, isMe: false)
    }

    public static func voice(id: String, name: String? = nil, number: Int? = nil, isGuess: Bool = false,
                             isUserSet: Bool = false, isMe: Bool = false) -> MeetingSpeaker {
        MeetingSpeaker(id: id, name: name, number: number, isGuess: isGuess, isUserSet: isUserSet, isMe: isMe)
    }

    /// "You", "Sam", "Sam?" or "Speaker 2".
    public var label: String {
        if isMe { return "You" }
        if let name { return isGuess ? name + "?" : name }
        return SpeakerLabel.text(forNumber: number ?? 1)
    }

    public var text: String { label }

    public var needsCheck: Bool { !isMe && (isGuess || name == nil) }

    /// The speakers of a meeting from its lines and invitees by the naming rules, in order of first appearance.
    /// `remembered` holds the remembered named voice each voice number resembles, if any.
    public static func derive(lines: [TranscriptLine], invitees: [Invitee],
                              remembered: [Int: RememberedMatch] = [:]) -> [MeetingSpeaker] {
        let labels = MeetingVoiceLabels.make(
            lines: lines.map { ($0.track.rawValue, $0.speakerNumber, $0.text) },
            candidates: invitees.filter { $0.response != .declined }, remembered: remembered).labels
        var seen = Set<String>()
        var result: [MeetingSpeaker] = []
        for line in lines where seen.insert(line.speakerID).inserted {
            if line.track == .me {
                result.append(.voice(id: line.speakerID, isMe: true))
                continue
            }
            let voice = Int(line.speakerID) ?? 1
            if let label = labels.first(where: { $0.voice == voice }), let name = label.name {
                result.append(.voice(id: line.speakerID, name: name, isGuess: label.isGuess, isUserSet: label.source == .userSet))
            } else {
                result.append(.voice(id: line.speakerID, number: voice))
            }
        }
        return result
    }
}

public struct MeetingVoiceLabels: Equatable, Sendable {
    /// One per voice, in voice number order.
    public var labels: [VoiceLabel]
    /// One per input line, same order.
    public var speakers: [MeetingSpeaker]

    public static func make(lines: [(track: String, voice: Int?, text: String)], candidates: [Invitee],
                            remembered: [Int: RememberedMatch] = [:]) -> MeetingVoiceLabels {
        let voices = Set(lines.compactMap { $0.track == "them" ? $0.voice : nil }).sorted()
        let evidence = voices.map { v in
            VoiceEvidence(voice: v, lines: lines.filter { $0.track == "them" && $0.voice == v }.map(\.text),
                          remembered: remembered[v])
        }
        let labels = VoiceNaming.label(evidence: evidence, candidates: candidates)
        let speakers = lines.map { line -> MeetingSpeaker in
            let text = VoiceNaming.speakerText(track: line.track, voice: line.voice, labels: labels)
            let guess = line.track == "them" ? line.voice.flatMap { v in labels.first { $0.voice == v } }?.isGuess ?? false : false
            return MeetingSpeaker(text: text, isGuess: guess)
        }
        return MeetingVoiceLabels(labels: labels, speakers: speakers)
    }
}
