import Foundation
import Accelerate

// Telling the voices of a meeting's other side apart: from voice prints, no model and no files here.

/// What one stretch of speech sounds like, as numbers.
public struct VoicePrint: Equatable, Hashable, Sendable, Codable {
    public let values: [Float]

    public init(values: [Float]) { self.values = values }

    /// Cosine similarity; 0 when either print is silent or the lengths differ.
    public func cosine(to other: VoicePrint) -> Double {
        guard values.count == other.values.count else { return 0 }
        var dot = 0.0, a = 0.0, b = 0.0
        for i in 0..<values.count {
            let x = Double(values[i]), y = Double(other.values[i])
            dot += x * y
            a += x * x
            b += y * y
        }
        let norm = (a * b).squareRoot()
        return norm > 0 ? dot / norm : 0
    }
}

public struct VoiceLine: Equatable, Sendable {
    /// The transcript line's id.
    public let id: String
    public let startMs: Int
    public let endMs: Int
    public var durationMs: Int { endMs - startMs }

    public init(id: String, startMs: Int, endMs: Int) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
    }
}

public struct VoiceWindow: Equatable, Sendable {
    public let lineID: String
    public let startMs: Int
    public let endMs: Int

    public init(lineID: String, startMs: Int, endMs: Int) {
        self.lineID = lineID
        self.startMs = startMs
        self.endMs = endMs
    }
}

public enum VoiceConstants {
    public static let windowMs = 1500, hopMs = 750
    public static let anchorMs = 2000, minUsedLineMs = 500
    public static let minVoiceMs = 8000, minVoiceLines = 2
    public static let pruningLevels: [Double] = [0.02, 0.05, 0.08, 0.11, 0.14, 0.17, 0.2]
    public static let maxVoices = 10
    public static let mergeSimilarity = 0.70
}

public enum VoiceWindows {
    /// Windows to make voice prints from. A line shorter than `minUsedLineMs` gets none. A line of at least that
    /// length gets windows of `windowMs` every `hopMs` from its start while a whole window fits; a line shorter
    /// than `windowMs` gets one window covering the line.
    public static func plan(lines: [VoiceLine]) -> [VoiceWindow] {
        var out: [VoiceWindow] = []
        for line in lines where line.durationMs >= VoiceConstants.minUsedLineMs {
            if line.durationMs < VoiceConstants.windowMs {
                out.append(VoiceWindow(lineID: line.id, startMs: line.startMs, endMs: line.endMs))
                continue
            }
            var start = line.startMs
            while start + VoiceConstants.windowMs <= line.endMs {
                out.append(VoiceWindow(lineID: line.id, startMs: start, endMs: start + VoiceConstants.windowMs))
                start += VoiceConstants.hopMs
            }
        }
        return out
    }
}

public struct LinePrints: Equatable, Sendable {
    public let line: VoiceLine
    /// One per planned window of the line, in order; empty for a skipped line.
    public let prints: [VoicePrint]

    public init(line: VoiceLine, prints: [VoicePrint]) {
        self.line = line
        self.prints = prints
    }
}

public struct VoiceGrouping: Equatable, Sendable {
    /// Line id to speaker number, 1-based, 1 = most speech.
    public let speakerOfLine: [String: Int]
    public let speakerCount: Int

    public static func group(_ lines: [LinePrints]) -> VoiceGrouping {
        // Sorted, so the order of the input never matters.
        let sorted = lines.sorted { ($0.line.startMs, $0.line.endMs, $0.line.id) < ($1.line.startMs, $1.line.endMs, $1.line.id) }
        let used = sorted.filter { $0.line.durationMs >= VoiceConstants.minUsedLineMs && !$0.prints.isEmpty }
        guard !used.isEmpty else { return VoiceGrouping(speakerOfLine: [:], speakerCount: 0) }
        var anchors = used.filter { $0.line.durationMs >= VoiceConstants.anchorMs }
        if anchors.isEmpty { anchors = used }

        let anchorPrints = anchors.map { lineAverage($0.prints) }
        let anchorLines = anchors.map(\.line)
        var labels = SpectralClustering.cluster(anchorPrints)
        labels = VoiceMath.merge(labels: labels, prints: anchorPrints)
        labels = VoiceFloor.fold(labels: labels, lines: anchorLines, prints: anchorPrints)

        // Each voice's average print, from its anchors.
        let voiceIDs = VoiceMath.firstAppearance(labels)
        let voicePrints = voiceIDs.map { id in
            average(anchorPrints.enumerated().filter { labels[$0.offset] == id }.map(\.element))
        }

        var voiceOf: [String: Int] = [:]  // line id -> index into voiceIDs
        for (i, anchor) in anchors.enumerated() { voiceOf[anchor.line.id] = voiceIDs.firstIndex(of: labels[i]) }
        for item in used where voiceOf[item.line.id] == nil {
            voiceOf[item.line.id] = VoiceAssign.nearest(to: lineAverage(item.prints), in: voicePrints)
        }
        // Lines too short to hear a voice in take the voice of the nearest used line in time, the earlier on a tie.
        let usedIDs = Set(used.map(\.line.id))
        for item in sorted where !usedIDs.contains(item.line.id) {
            var best: LinePrints?
            var bestGap = Int.max
            for other in used {
                let gap = max(0, item.line.startMs - other.line.endMs, other.line.startMs - item.line.endMs)
                if gap < bestGap { best = other; bestGap = gap }
            }
            if let best { voiceOf[item.line.id] = voiceOf[best.line.id] }
        }

        // Numbers: most line time first, a tie to the voice whose first line starts earlier.
        var time = [Int](repeating: 0, count: voiceIDs.count)
        var first = [Int](repeating: Int.max, count: voiceIDs.count)
        for item in sorted {
            guard let v = voiceOf[item.line.id] else { continue }
            time[v] += item.line.durationMs
            first[v] = min(first[v], item.line.startMs)
        }
        let order = voiceIDs.indices.sorted { a, b in
            time[a] != time[b] ? time[a] > time[b] : first[a] < first[b]
        }
        var number = [Int](repeating: 0, count: voiceIDs.count)
        for (rank, v) in order.enumerated() { number[v] = rank + 1 }
        var out: [String: Int] = [:]
        for (id, v) in voiceOf { out[id] = number[v] }
        return VoiceGrouping(speakerOfLine: out, speakerCount: voiceIDs.count)
    }

    /// One print per line: the sum of its windows' unit prints (only its direction matters).
    private static func lineAverage(_ prints: [VoicePrint]) -> VoicePrint { average(prints) }

    private static func average(_ prints: [VoicePrint]) -> VoicePrint {
        guard let first = prints.first else { return VoicePrint(values: []) }
        var sum = [Double](repeating: 0, count: first.values.count)
        for p in prints where p.values.count == sum.count {
            let u = VoiceMath.unit(p.values.map(Double.init))
            for i in 0..<sum.count { sum[i] += u[i] }
        }
        return VoicePrint(values: sum.map { Float($0) })
    }
}

public enum SpeakerLabel {
    public static func text(forNumber n: Int) -> String { "Speaker \(n)" }
}

public enum VoiceStatus: Equatable, Sendable { case idle, working, failed }

public enum VoiceStatusCaption {
    public static func text(for status: VoiceStatus) -> String? {
        switch status {
        case .idle: nil
        case .working: "Telling voices apart…"
        case .failed: "Ding could not tell the voices apart."
        }
    }
}

public enum VoiceAssign {
    /// Index of the voice average print with the highest cosine similarity, the lowest index on a tie.
    public static func nearest(to print: VoicePrint, in voices: [VoicePrint]) -> Int? {
        var best: Int?
        var bestSimilarity = -Double.infinity
        for (i, voice) in voices.enumerated() {
            let s = print.cosine(to: voice)
            if s > bestSimilarity { best = i; bestSimilarity = s }
        }
        return best
    }
}

public enum VoiceFloor {
    /// Voices with under `minVoiceMs` of speech or under `minVoiceLines` lines are folded into the nearest voice that
    /// has enough (by cosine of the average prints); with none that has, into the one with the most speech.
    /// One entry per line in each array, `prints` being the line's average print. Labels that survive keep their number.
    public static func fold(labels: [Int], lines: [VoiceLine], prints: [VoicePrint]) -> [Int] {
        guard !labels.isEmpty, labels.count == lines.count, labels.count == prints.count else { return labels }
        let order = VoiceMath.firstAppearance(labels)
        var ms: [Int: Int] = [:], count: [Int: Int] = [:], sum: [Int: [Double]] = [:]
        for (i, label) in labels.enumerated() {
            ms[label, default: 0] += lines[i].durationMs
            count[label, default: 0] += 1
            let u = VoiceMath.unit(prints[i].values.map(Double.init))
            var s = sum[label] ?? [Double](repeating: 0, count: u.count)
            if s.count == u.count { for k in 0..<u.count { s[k] += u[k] } }
            sum[label] = s
        }
        var real = order.filter { ms[$0]! >= VoiceConstants.minVoiceMs && count[$0]! >= VoiceConstants.minVoiceLines }
        if real.isEmpty {
            let top = order.reduce(order[0]) { ms[$1]! > ms[$0]! ? $1 : $0 }
            return labels.map { _ in top }
        }
        real = real.enumerated().sorted { a, b in
            ms[a.element]! != ms[b.element]! ? ms[a.element]! > ms[b.element]! : a.offset < b.offset
        }.map(\.element)
        let centres = real.map { VoicePrint(values: sum[$0]!.map { Float($0) }) }
        return labels.enumerated().map { i, label in
            if real.contains(label) { return label }
            return VoiceAssign.nearest(to: prints[i], in: centres).map { real[$0] } ?? label
        }
    }
}

/// Spectral clustering on the cosine graph of the prints, the count of voices from the largest eigengap,
/// tried at several pruning levels with the best separated kept (as Yogurt's cluster.ts does).
public enum SpectralClustering {
    /// Past this many prints the graph is built on an even sample; the rest join the nearest group.
    static let maxPoints = 800
    static let kmeansStarts = 10

    /// One label per print in input order, 0-based and numbered by first appearance.
    public static func cluster(_ prints: [VoicePrint]) -> [Int] {
        let n = prints.count
        if n == 0 { return [] }
        let dim = prints[0].values.count
        let raw = prints.map { VoiceMath.unit($0.values.map(Double.init)) }
        // What every print shares (the call's codec, the room) is taken off, leaving the voice.
        let centre = VoiceMath.mean(raw, dim: dim)
        let x = raw.map { v in VoiceMath.unit((0..<dim).map { v[$0] - centre[$0] }) }
        var use = Array(0..<n)
        if use.count > maxPoints {
            let step = Double(use.count) / Double(maxPoints)
            use = (0..<maxPoints).map { use[Int((Double($0) * step).rounded(.down))] }
        }
        if use.count < 4 { return [Int](repeating: 0, count: n) }

        let points = use.map { x[$0] }
        let affinity = points.map { a in points.map { b in max(0, VoiceMath.dot(a, b)) } }
        let levels = VoiceConstants.pruningLevels.map { level(affinity, $0) }
        var best = levels[0]
        for l in levels.dropFirst() where l.ratio < best.ratio { best = l }

        // Every print joins the nearest group centre.
        let centres = (0..<best.k).map { c in
            VoiceMath.unit(VoiceMath.mean(use.indices.filter { best.labels[$0] == c }.map { x[use[$0]] }, dim: dim))
        }
        var labels = x.map { v -> Int in
            var b = 0
            for (j, c) in centres.enumerated() where VoiceMath.dot(v, c) > VoiceMath.dot(v, centres[b]) { b = j }
            return b
        }
        // Groups that are the same voice become one (raw prints: centring would make a lone voice look like noise).
        labels = VoiceMath.merge(labels: labels, prints: prints)
        return VoiceMath.renumber(labels)
    }

    struct Level { let k: Int; let ratio: Double; let labels: [Int] }

    /// One pruning level: the count from the eigengap, how well it separates (smaller is better), and the labels.
    static func level(_ affinity: [[Double]], _ p: Double) -> Level {
        let n = affinity.count
        let keep = max(2, Int((p * Double(n)).rounded(.down)))
        let pruned = affinity.map { row -> [Double] in
            let cut = row.sorted(by: >)[min(keep, n) - 1]
            return row.map { $0 >= cut ? $0 : 0 }
        }
        var sym = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for i in 0..<n { for j in 0..<n { sym[i][j] = (pruned[i][j] + pruned[j][i]) / 2 } }
        let d = sym.map { 1 / ($0.reduce(0, +) + 1e-9).squareRoot() }
        var lap = sym
        for i in 0..<n { for j in 0..<n { lap[i][j] = (i == j ? 1 : 0) - d[i] * sym[i][j] * d[j] } }
        let (vals, vecs) = VoiceMath.symmetricEigen(lap)
        let kmax = min(VoiceConstants.maxVoices, n - 1)
        let gaps = (0..<kmax).map { vals[$0 + 1] - vals[$0] }
        // At least two: the gap after the first eigenvalue only says the graph is connected.
        var k = 2
        if kmax >= 2 { for i in 2...kmax where gaps[i - 1] > gaps[k - 1] { k = i } }
        let ratio = p / (gaps[k - 1] + 1e-9)
        let rows = (0..<n).map { r in VoiceMath.unit((0..<k).map { vecs[$0][r] }) }
        return Level(k: k, ratio: ratio, labels: kmeans(rows, k: k))
    }

    /// k-means with k-means++ starts, the best of several, from a seeded generator.
    static func kmeans(_ points: [[Double]], k: Int, seed: UInt32 = 1) -> [Int] {
        let n = points.count
        var s = seed
        func random() -> Double {
            s = s &* 1664525 &+ 1013904223
            return Double(s) / 4294967296.0
        }
        if k >= n { return Array(0..<n) }
        func dist(_ a: [Double], _ b: [Double]) -> Double {
            var t = 0.0
            for i in 0..<a.count { t += (a[i] - b[i]) * (a[i] - b[i]) }
            return t
        }
        var best: (labels: [Int], cost: Double)?
        for _ in 0..<kmeansStarts {
            var centres = [points[Int((random() * Double(n)).rounded(.down))]]
            while centres.count < k {
                let d = points.map { p in centres.map { dist(p, $0) }.min()! }
                var r = random() * d.reduce(0, +)
                var i = 0
                while i < n - 1 {
                    r -= d[i]
                    if r > 0 { i += 1 } else { break }
                }
                centres.append(points[i])
            }
            var labels = [Int](repeating: -1, count: n)
            for _ in 0..<100 {
                let next = points.map { p -> Int in
                    var b = 0
                    var bd = Double.infinity
                    for (j, c) in centres.enumerated() {
                        let x = dist(p, c)
                        if x < bd { bd = x; b = j }
                    }
                    return b
                }
                let moved = next != labels
                labels = next
                for j in 0..<k {
                    let mine = points.indices.filter { labels[$0] == j }.map { points[$0] }
                    if !mine.isEmpty { centres[j] = VoiceMath.mean(mine, dim: points[0].count) }
                }
                if !moved { break }
            }
            let cost = points.indices.reduce(0.0) { $0 + dist(points[$1], centres[labels[$1]]) }
            if best == nil || cost < best!.cost { best = (labels, cost) }
        }
        return best!.labels
    }
}

enum VoiceMath {
    static func unit(_ v: [Double]) -> [Double] {
        var n = 0.0
        for x in v { n += x * x }
        n = n.squareRoot()
        if n == 0 { n = 1 }
        return v.map { $0 / n }
    }

    static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<min(a.count, b.count) { s += a[i] * b[i] }
        return s
    }

    static func mean(_ rows: [[Double]], dim: Int) -> [Double] {
        var m = [Double](repeating: 0, count: dim)
        for r in rows { for i in 0..<dim { m[i] += r[i] / Double(rows.count) } }
        return m
    }

    /// The distinct labels, in order of first appearance.
    static func firstAppearance(_ labels: [Int]) -> [Int] {
        var seen = Set<Int>()
        return labels.filter { seen.insert($0).inserted }
    }

    static func renumber(_ labels: [Int]) -> [Int] {
        let order = firstAppearance(labels)
        return labels.map { order.firstIndex(of: $0)! }
    }

    /// Groups whose average prints have cosine above `mergeSimilarity` become one (the earlier group's label stays).
    static func merge(labels: [Int], prints: [VoicePrint]) -> [Int] {
        let groups = firstAppearance(labels)
        let units = prints.map { unit($0.values.map(Double.init)) }
        let dim = units.first?.count ?? 0
        let centres = groups.map { g in unit(mean(units.indices.filter { labels[$0] == g }.map { units[$0] }, dim: dim)) }
        var parent = Dictionary(uniqueKeysWithValues: groups.map { ($0, $0) })
        func root(_ g: Int) -> Int { parent[g] == g ? g : root(parent[g]!) }
        for a in 0..<groups.count {
            for b in (a + 1)..<max(a + 1, groups.count) where dot(centres[a], centres[b]) > VoiceConstants.mergeSimilarity {
                parent[root(groups[b])] = root(groups[a])
            }
        }
        return labels.map(root)
    }

    /// Eigenvalues ascending and the matching eigenvectors (`vectors[j]` is eigenvector j) of a symmetric matrix.
    static func symmetricEigen(_ m: [[Double]]) -> (values: [Double], vectors: [[Double]]) {
        let n = m.count
        var a = [Double](repeating: 0, count: n * n)
        for i in 0..<n { for j in 0..<n { a[j * n + i] = m[i][j] } }
        var w = [Double](repeating: 0, count: n)
        var jobz = CChar(UInt8(ascii: "V")), uplo = CChar(UInt8(ascii: "U"))
        var nn = __CLPK_integer(n), lda = nn, lwork: __CLPK_integer = -1, info: __CLPK_integer = 0
        var query = 0.0
        dsyev_(&jobz, &uplo, &nn, &a, &lda, &w, &query, &lwork, &info)
        lwork = __CLPK_integer(query)
        var work = [Double](repeating: 0, count: Int(lwork))
        dsyev_(&jobz, &uplo, &nn, &a, &lda, &w, &work, &lwork, &info)
        let vectors = (0..<n).map { j in Array(a[(j * n)..<((j + 1) * n)]) }
        return (w, vectors)
    }
}

/// The credit for the voice model and the library that runs it, shown under Settings.
public enum VoiceCredit {
    public static let text = "Voice separation uses TitaNet Large by NVIDIA, licensed under CC BY 4.0 (creativecommons.org/licenses/by/4.0/). The weights are converted to ONNX; no other changes were made. It runs on sherpa-onnx (Apache-2.0) and ONNX Runtime (MIT)."
}
