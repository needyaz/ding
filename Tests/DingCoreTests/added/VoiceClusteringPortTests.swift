import XCTest
@testable import DingCore

/// The cases of Yogurt's voices.test.ts for clustering, folding and assigning, as far as they apply here.
final class VoiceClusteringPortTests: DingCoreTestCase {
    /// Prints scattered around a direction of their own per voice, from a seeded generator.
    private func voices(_ sizes: [Int], spread: Double = 0.35, dim: Int = 64) -> (prints: [VoicePrint], truth: [Int]) {
        var s: UInt32 = 7
        func rnd() -> Double { s = s &* 1664525 &+ 1013904223; return Double(s) / 4294967296.0 - 0.5 }
        let centres = sizes.map { _ in (0..<dim).map { _ in rnd() } }
        var prints: [VoicePrint] = [], truth: [Int] = []
        for (v, n) in sizes.enumerated() {
            for _ in 0..<n {
                prints.append(VoicePrint(values: centres[v].map { Float($0 + rnd() * spread) }))
                truth.append(v)
            }
        }
        return (prints, truth)
    }

    private func sameGroups(_ a: [Int], _ b: [Int]) -> Bool {
        a.indices.allSatisfy { i in a.indices.allSatisfy { j in (a[i] == a[j]) == (b[i] == b[j]) } }
    }

    func testFindsHowManyVoicesAndWhoIsWho() {
        for sizes in [[80, 60], [90, 70, 50], [60, 60, 50, 40, 30]] {
            let (prints, truth) = voices(sizes)
            let labels = SpectralClustering.cluster(prints)
            XCTAssertEqual(Set(labels).count, sizes.count, "\(sizes)")
            XCTAssertTrue(sameGroups(labels, truth), "\(sizes)")
        }
    }

    func testOneVoiceStaysOne() {
        XCTAssertEqual(Set(SpectralClustering.cluster(voices([150]).prints)).count, 1)
    }

    func testSameEachTimeAndLabelsComeByFirstAppearance() {
        let (prints, _) = voices([50, 40, 30])
        let labels = SpectralClustering.cluster(prints)
        XCTAssertEqual(labels, SpectralClustering.cluster(prints))
        XCTAssertEqual(labels.first, 0)
    }

    func testNothingAndAlmostNothing() {
        XCTAssertEqual(SpectralClustering.cluster([]), [])
        XCTAssertEqual(SpectralClustering.cluster([VoicePrint(values: [1, 0])]), [0])
        XCTAssertEqual(Set(SpectralClustering.cluster([VoicePrint(values: [1, 0]), VoicePrint(values: [0.9, 0.1])])).count, 1)
    }

    func testFoldingSmallVoices() {
        func line(_ ms: Int) -> VoiceLine { VoiceLine(id: "l\(ms)", startMs: 0, endMs: ms) }
        func p(_ v: [Float]) -> VoicePrint { VoicePrint(values: v) }
        // With no voice that has enough, everything goes with the one heard most.
        XCTAssertEqual(VoiceFloor.fold(labels: [0, 3], lines: [line(6000), line(5000)], prints: [p([1, 0]), p([0, 1])]), [0, 0])
        // A few seconds, or a single long line, goes to the nearest voice that has enough.
        let labels = [0, 0, 1, 1, 2, 3]
        let lines = [6000, 6000, 5000, 5000, 3000, 20_000].map(line)
        let prints = [p([1, 0]), p([1, 0.1]), p([0, 1]), p([0.1, 1]), p([0.9, 0.3]), p([0.2, 1])]
        XCTAssertEqual(VoiceFloor.fold(labels: labels, lines: lines, prints: prints), [0, 0, 1, 1, 0, 1])
    }

    func testNearestVoiceByCosine() {
        let voices = [VoicePrint(values: [1, 0]), VoicePrint(values: [0, 1])]
        XCTAssertEqual(VoiceAssign.nearest(to: VoicePrint(values: [0.2, 0.9]), in: voices), 1)
        XCTAssertEqual(VoiceAssign.nearest(to: VoicePrint(values: [1, 1]), in: voices), 0, "a tie goes to the lowest index")
        XCTAssertNil(VoiceAssign.nearest(to: VoicePrint(values: [1, 1]), in: []))
    }
}
