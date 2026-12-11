import XCTest
@testable import DingCore

/// The remembered-voice library: numbers only, linked at 0.70, forgotten on request, expired after 90 days.
final class VoiceMemoryTests: DingCoreTestCase {
    private let day: TimeInterval = 86_400
    private let end = Date(timeIntervalSince1970: 1_000_000)
    private func p(_ v: Float...) -> VoicePrint { VoicePrint(values: v) }

    private func named(_ name: String, _ print: VoicePrint, meetings: [String] = ["a"], count: Int = 1) -> RememberedVoice {
        RememberedVoice(name: name, print: print, lineCount: count, meetingIDs: meetings, lastMeetingEnd: end)
    }

    private func unknown(_ print: VoicePrint, meetings: [String] = ["a"], ended: Date? = nil) -> RememberedVoice {
        RememberedVoice(name: nil, print: print, lineCount: 1, meetingIDs: meetings, lastMeetingEnd: ended ?? end)
    }

    // MARK: Prints

    func testSimilarityIsTheCosine() {
        XCTAssertEqual(p(1, 0, 0).similarity(to: p(1, 0, 0)), 1, accuracy: 1e-9)
        XCTAssertEqual(p(1, 0, 0).similarity(to: p(0, 1, 0)), 0, accuracy: 1e-9)
        XCTAssertEqual(p(1, 0, 0).similarity(to: p(-1, 0, 0)), -1, accuracy: 1e-9)
        XCTAssertEqual(p(1, 0).similarity(to: p(1, 0, 0)), 0)
        XCTAssertEqual(VoicePrint(values: []).similarity(to: VoicePrint(values: [])), 0)
        XCTAssertEqual(p(0, 0).similarity(to: p(1, 0)), 0)
    }

    func testAverageIsWeighted() {
        let mean = VoicePrint.average([(p(1, 0), 3), (p(0, 1), 1)])
        XCTAssertEqual(mean, p(0.75, 0.25))
        XCTAssertNil(VoicePrint.average([]))
        XCTAssertNil(VoicePrint.average([(p(1, 0), 0)]))
    }

    func testLibrariesCompareByTheirVoicesNotTheIds() {
        XCTAssertEqual(VoiceLibrary(voices: [named("Sam", p(1, 0))]), VoiceLibrary(voices: [named("Sam", p(1, 0))]))
        XCTAssertNotEqual(VoiceLibrary(voices: [named("Sam", p(1, 0))]), VoiceLibrary(voices: [named("Kim", p(1, 0))]))
        XCTAssertNotEqual(VoiceLibrary(voices: [named("Sam", p(1, 0)), unknown(p(0, 1))]),
                          VoiceLibrary(voices: [unknown(p(0, 1)), named("Sam", p(1, 0))]))
        XCTAssertNotEqual(VoiceLibrary(voices: [named("Sam", p(1, 0))]), VoiceLibrary())
    }

    // MARK: Named

    func testNamedVoicesUpdateByName() {
        var library = VoiceLibrary()
        library.rememberNamed(name: "Sam", print: p(1, 0), lineCount: 3, meetingID: "a", meetingEnd: end, sample: "one")
        library.rememberNamed(name: " sam ", print: p(0, 1), lineCount: 1, meetingID: "b", meetingEnd: end.addingTimeInterval(60), sample: "two")
        library.rememberNamed(name: "Sam", print: p(1, 0), lineCount: 1, meetingID: "b", meetingEnd: end, sample: nil)
        XCTAssertEqual(library.voices.count, 1)
        let sam = library.voices[0]
        XCTAssertEqual(sam.name, "Sam")
        XCTAssertEqual(sam.lineCount, 5)
        XCTAssertEqual(sam.meetingIDs, ["a", "b"])
        XCTAssertEqual(sam.lastMeetingEnd, end.addingTimeInterval(60))
        XCTAssertEqual(sam.sample, "one")
        library.rememberNamed(name: "Pat", print: p(1, 0), lineCount: 1, meetingID: "a", meetingEnd: end, sample: nil)
        XCTAssertEqual(library.voices.count, 2)
    }

    func testNamesIgnoreAccents() {
        var library = VoiceLibrary()
        library.rememberNamed(name: "José", print: p(1, 0), lineCount: 1, meetingID: "a", meetingEnd: end, sample: nil)
        library.rememberNamed(name: "jose", print: p(1, 0), lineCount: 1, meetingID: "b", meetingEnd: end, sample: nil)
        XCTAssertEqual(library.voices.count, 1)
    }

    // MARK: Unknown

    func testUnknownVoicesLinkAtTheThresholdAndNeverToNamedOnes() {
        var library = VoiceLibrary(voices: [named("Sam", p(1, 0, 0))])
        library.rememberUnknown(print: p(1, 0, 0), lineCount: 1, meetingID: "a", meetingEnd: end, sample: nil)
        XCTAssertEqual(library.voices.count, 2)
        library.rememberUnknown(print: p(0.7, 0.714, 0), lineCount: 1, meetingID: "b", meetingEnd: end, sample: nil)
        XCTAssertEqual(library.voices.count, 2)
        XCTAssertEqual(library.voices[1].meetingIDs, ["a", "b"])
    }

    func testBelowTheThresholdMakesAnotherVoice() {
        var library = VoiceLibrary()
        library.rememberUnknown(print: p(1, 0), lineCount: 1, meetingID: "a", meetingEnd: end, sample: nil)
        library.rememberUnknown(print: p(0.69, 0.7239), lineCount: 1, meetingID: "b", meetingEnd: end, sample: nil)
        XCTAssertEqual(library.voices.count, 2)
    }

    func testBestMatchPicksTheHighestOfTheKinds() {
        XCTAssertNil(VoiceLibrary().bestMatch(for: p(1, 0), among: .all))
        let library = VoiceLibrary(voices: [named("Sam", p(0.8, 0.6)), unknown(p(1, 0)), named("Pat", p(0, 1))])
        XCTAssertEqual(library.bestMatch(for: p(1, 0), among: .all)?.voice.name, nil)
        XCTAssertEqual(library.bestMatch(for: p(1, 0), among: .named)?.voice.name, "Sam")
        XCTAssertNil(VoiceLibrary(voices: [named("Sam", p(1, 0))]).bestMatch(for: p(1, 0), among: .unknown))
    }

    // MARK: Naming, merging

    func testNamingAnUnknownVoice() {
        let u = unknown(p(1, 0), meetings: ["a", "b"])
        var library = VoiceLibrary(voices: [u])
        XCTAssertEqual(library.name(u.id, as: " Sam "), ["a", "b"])
        XCTAssertEqual(library.voices[0].name, "Sam")
        XCTAssertEqual(library.name(u.id, as: "  "), [])
        XCTAssertEqual(library.voices[0].name, "Sam")
    }

    func testNamingIntoAnExistingNameMerges() {
        let sam = named("Sam", p(1, 0), meetings: ["a"])
        let u = unknown(p(1, 0), meetings: ["b", "c"])
        var library = VoiceLibrary(voices: [sam, u])
        XCTAssertEqual(library.name(u.id, as: "sam"), ["a", "b", "c"])
        XCTAssertEqual(library.voices.map(\.id), [sam.id])
    }

    func testMerge() {
        let target = unknown(p(1, 0), meetings: ["a", "b"])
        let source = named("Sam", p(1, 0), meetings: ["b", "c"], count: 2)
        var library = VoiceLibrary(voices: [target, source])
        library.merge(target.id, into: target.id)
        library.merge(UUID(), into: target.id)
        XCTAssertEqual(library.voices.count, 2)
        library.merge(source.id, into: target.id)
        XCTAssertEqual(library.voices.count, 1)
        XCTAssertEqual(library.voices[0].id, target.id)
        XCTAssertEqual(library.voices[0].name, "Sam")
        XCTAssertEqual(library.voices[0].lineCount, 3)
        XCTAssertEqual(library.voices[0].meetingIDs, ["a", "b", "c"])
    }

    // MARK: Expiry, forgetting, pairs

    func testExpiry() {
        let now = end.addingTimeInterval(200 * day)
        var library = VoiceLibrary(voices: [
            unknown(p(1, 0), ended: now.addingTimeInterval(-91 * day)),
            unknown(p(0, 1), ended: now.addingTimeInterval(-90 * day)),
            unknown(p(1, 1), meetings: ["a", "b"], ended: now.addingTimeInterval(-200 * day)),
            RememberedVoice(name: "Sam", print: p(1, 2), lineCount: 1, meetingIDs: ["a"], lastMeetingEnd: now.addingTimeInterval(-200 * day)),
        ])
        library.expire(now: now)
        XCTAssertEqual(library.voices.count, 3)
        XCTAssertFalse(library.voices.contains { $0.print == p(1, 0) })
    }

    func testForgetting() {
        let a = named("Sam", p(1, 0)), b = unknown(p(0, 1))
        var library = VoiceLibrary(voices: [a, b])
        library.forgetUnknown()
        XCTAssertEqual(library.voices.map(\.id), [a.id])
        library = VoiceLibrary(voices: [a, b])
        library.delete(a.id)
        XCTAssertEqual(library.voices.map(\.id), [b.id])
        library.forgetAll()
        XCTAssertTrue(library.voices.isEmpty)
    }

    func testSimilarPairsAreOnceEachHighestFirst() {
        let a = named("Sam", p(1, 0)), b = unknown(p(0.9, 0.436)), c = unknown(p(0, 1)), d = named("Pat", p(0.6, 0.8))
        let library = VoiceLibrary(voices: [a, b, c, d])
        let pairs = library.similarPairs()
        XCTAssertEqual(pairs.map { [$0.first, $0.second] }, [[a.id, b.id], [b.id, d.id], [c.id, d.id]])
        XCTAssertTrue(pairs[0].similarity >= pairs[1].similarity)
    }

    // MARK: Text and coding

    func testText() {
        XCTAssertEqual(VoiceMemoryText.updatedNotice(name: "Sam", meetings: 4), "Sam: updated in 4 past meetings")
        XCTAssertEqual(VoiceMemoryText.updatedNotice(name: "Sam", meetings: 1), "Sam: updated in 1 past meeting")
        XCTAssertNil(VoiceMemoryText.updatedNotice(name: "Sam", meetings: 0))
        XCTAssertEqual(VoiceMemoryText.meetingCount(1), "1 meeting")
        XCTAssertEqual(VoiceMemoryText.meetingCount(3), "3 meetings")
        XCTAssertEqual(VoiceMemoryText.forgetPrompt(count: 3), "Forget 3 voices? This cannot be undone.")
        XCTAssertEqual(VoiceMemoryText.forgetPrompt(count: 1), "Forget 1 voice? This cannot be undone.")
        XCTAssertTrue(VoiceMemoryText.explanation.hasPrefix("Ding keeps a voice print"))
    }

    func testTheLibraryRoundTripsAsNumbersOnly() throws {
        let library = VoiceLibrary(voices: [named("Sam", p(1, 0)), unknown(p(0, 1))])
        let data = try JSONEncoder().encode(library)
        XCTAssertEqual(try JSONDecoder().decode(VoiceLibrary.self, from: data), library)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Array(json.keys), ["voices"])
        let keys = Set((json["voices"] as? [[String: Any]] ?? []).flatMap(\.keys))
        XCTAssertTrue(keys.isSubset(of: ["id", "name", "print", "lineCount", "meetingIDs", "lastMeetingEnd", "sample"]))
    }
}
