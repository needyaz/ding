import XCTest
import DingCore

final class BlindOpenFindingsTests: XCTestCase {
    private let sam = Invitee(name: "Sam Lee", email: "sam@x.com")
    private let riley = Invitee(name: "Riley Okafor", email: "riley@x.com")

    func testOrdinaryWordsAfterIntroductionPhraseAreNotNames() {
        for line in ["It's raining", "This is huge", "I'm sad"] {
            XCTAssertNil(SelfIntroduction.name(in: line), "Expected no name in \"\(line)\" but one was returned")
        }
    }

    func testRealIntroductionsStillGiveNames() {
        XCTAssertEqual(SelfIntroduction.name(in: "This is Sam"), "Sam", "Expected the name Sam")
        XCTAssertEqual(SelfIntroduction.name(in: "this is sam"), "sam", "Expected the name sam")
        XCTAssertEqual(SelfIntroduction.name(in: "this is riley"), "riley", "Expected the name riley")
        XCTAssertEqual(SelfIntroduction.name(in: "I'm Zed"), "Zed", "Expected the name Zed")
    }

    func testSadSpeakerIsNotTakenForAnInvitee() {
        let labels = VoiceNaming.label(
            evidence: [VoiceEvidence(voice: 1, lines: ["I'm sad"]), VoiceEvidence(voice: 2, lines: ["This is Sam"])],
            candidates: [sam, riley])
        XCTAssertEqual(labels.map(\.text), ["Riley Okafor?", "Sam Lee?"], "Expected the sad speaker to be the last one left")
        XCTAssertEqual(labels.map(\.source), [.lastOneLeft, .introduced], "Expected sources lastOneLeft then introduced")
    }

    func testWeatherAndSizeRemarksStayAnonymous() {
        for line in ["It's raining", "This is huge"] {
            let labels = VoiceNaming.label(evidence: [VoiceEvidence(voice: 1, lines: [line])], candidates: [])
            XCTAssertEqual(labels.map(\.text), ["Speaker 1"], "Expected \"\(line)\" to leave the voice as Speaker 1")
        }
    }

    func testGrayCalendarColorIsPointFiveFive() {
        let gray = CalendarColor.gray
        XCTAssertEqual(gray.red, 0.55, accuracy: 1e-9, "Expected gray red 0.55, got \(gray.red)")
        XCTAssertEqual(gray.green, 0.55, accuracy: 1e-9, "Expected gray green 0.55, got \(gray.green)")
        XCTAssertEqual(gray.blue, 0.55, accuracy: 1e-9, "Expected gray blue 0.55, got \(gray.blue)")
    }

    func testMergeSimilarityIsIndependentOfNamingThreshold() throws {
        XCTAssertEqual(VoiceConstants.mergeSimilarity, 0.70, accuracy: 1e-12, "Expected merge similarity 0.70")
        XCTAssertEqual(VoiceNamingThresholds.remembered, 0.70, accuracy: 1e-12, "Expected remembered threshold 0.70")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/DingCore/Voices.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let decl = source.components(separatedBy: "\n").filter { $0.contains("mergeSimilarity") && $0.contains("static let") }
        XCTAssertEqual(decl.count, 1, "Expected exactly one declaration of mergeSimilarity")
        XCTAssertFalse(decl.joined().contains("VoiceNamingThresholds"),
                       "Expected mergeSimilarity to carry its own number, but its declaration refers to VoiceNamingThresholds")
    }
}
