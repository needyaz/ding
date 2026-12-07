import XCTest
@testable import DingCore

final class VoiceNamingRulesTests: DingCoreTestCase {
    private let sam = Invitee(name: "Sam Lee", email: "sam@x.com")
    private let riley = Invitee(name: "Riley Okafor", email: "riley@x.com")

    private func texts(_ evidence: [VoiceEvidence], _ candidates: [Invitee] = []) -> [String] {
        VoiceNaming.label(evidence: evidence, candidates: candidates).map(\.text)
    }

    func testSelfIntroductionPhrases() {
        XCTAssertEqual(SelfIntroduction.name(in: "This is Sam"), "Sam")
        XCTAssertEqual(SelfIntroduction.name(in: "Sam here"), "Sam")
        XCTAssertEqual(SelfIntroduction.name(in: "it's Sam"), "Sam")
        XCTAssertEqual(SelfIntroduction.name(in: "I'm Sam"), "Sam")
        XCTAssertEqual(SelfIntroduction.name(in: "I am Sam"), "Sam")
        XCTAssertEqual(SelfIntroduction.name(in: "my name is Sam Lee."), "Sam Lee")
        XCTAssertEqual(SelfIntroduction.name(in: "Hi, this is Sam"), "Sam")
        for no in ["I'm running late", "it's fine", "this is a good point", "Sam said it here", "my name is one two three"] {
            XCTAssertNil(SelfIntroduction.name(in: no), no)
        }
    }

    func testOrdinarySentencesIntroduceNobody() {
        for no in ["This is interesting", "I'm muted", "it's working", "it's frozen", "over here", "Over here",
                   "This is Interesting"] {
            XCTAssertNil(SelfIntroduction.name(in: no), no)
        }
        XCTAssertEqual(SelfIntroduction.name(in: "this is sam"), "sam")
        let labels = VoiceNaming.label(
            evidence: [VoiceEvidence(voice: 1, lines: ["This is Sam"]), VoiceEvidence(voice: 2, lines: ["I'm muted"])],
            candidates: [Invitee(name: "Sam Lee", email: nil), Invitee(name: "Riley Okafor", email: nil)])
        XCTAssertEqual(labels.map(\.text), ["Sam Lee?", "Riley Okafor?"])
    }

    func testAgreementAndPlainWordsIntroduceNobody() {
        for no in ["Same here.", "Nobody here.", "It's Monday", "same here"] {
            XCTAssertNil(SelfIntroduction.name(in: no), no)
        }
        XCTAssertEqual(texts([VoiceEvidence(voice: 1, lines: ["Same here."]), VoiceEvidence(voice: 2, lines: ["This is Sam"])],
                             [sam, riley]), ["Riley Okafor?", "Sam Lee?"])
    }

    func testOrdinaryWordsAfterIntroductionPhrasesGiveNoName() {
        for no in ["It's raining", "This is huge", "I'm sad", "I'm hungry", "it's cold and wet", "This is amazing",
                   "I'm running late", "it's happiness", "this is so boring", "I'm exhausted", "This is dangerous",
                   "it's creative", "This is readable", "it's reddish", "This is fantastic", "It's sunny",
                   "I'm home", "This is fun", "This is terrible"] {
            XCTAssertNil(SelfIntroduction.name(in: no), no)
        }
        for yes in ["This is Sam", "this is sam", "this is riley", "I'm Zed"] {
            XCTAssertNotNil(SelfIntroduction.name(in: yes), yes)
        }
        XCTAssertEqual(SelfIntroduction.name(in: "I'm Zed"), "Zed")
        let labels = VoiceNaming.label(
            evidence: [VoiceEvidence(voice: 1, lines: ["I'm sad"]), VoiceEvidence(voice: 2, lines: ["This is Sam"])],
            candidates: [sam, riley])
        XCTAssertEqual(labels.map(\.text), ["Riley Okafor?", "Sam Lee?"])
        XCTAssertEqual(labels.map(\.source), [.lastOneLeft, .introduced])
        XCTAssertEqual(texts([VoiceEvidence(voice: 1, lines: ["It's raining", "This is huge"])]), ["Speaker 1"])
    }

    func testLowerCaseIntroductionCounts() {
        XCTAssertEqual(SelfIntroduction.name(in: "this is riley"), "riley")
        XCTAssertEqual(SelfIntroduction.name(in: "i'm riley"), "riley")
        XCTAssertEqual(texts([VoiceEvidence(voice: 1, lines: ["this is riley"])], [sam, riley]), ["Riley Okafor?"])
    }

    func testMatching() {
        let robert = Invitee(name: "Robert Chen", email: nil)
        let liz = Invitee(name: "Elizabeth Park", email: nil)
        XCTAssertEqual(SelfIntroduction.match("Bob", among: [robert]), robert)
        XCTAssertEqual(SelfIntroduction.match("Liz", among: [liz]), liz)
        XCTAssertEqual(SelfIntroduction.match("Sam", among: [sam]), sam)
        XCTAssertEqual(SelfIntroduction.match("sam lee", among: [sam]), sam)
        XCTAssertEqual(SelfIntroduction.match("Sem", among: [sam]), sam)
        XCTAssertNil(SelfIntroduction.match("Zed", among: [sam]))
    }

    func testSourceOrder() {
        let said = ["I'm Zed"]
        XCTAssertEqual(texts([VoiceEvidence(voice: 1, lines: said, userSetName: "Pat")]), ["Pat"])
        func remembered(_ s: Double) -> String {
            texts([VoiceEvidence(voice: 1, lines: [], remembered: RememberedMatch(name: "Ann", similarity: s))])[0]
        }
        XCTAssertEqual(remembered(0.70), "Ann")
        XCTAssertEqual(remembered(0.69), "Ann?")
        XCTAssertEqual(remembered(0.55), "Ann?")
        XCTAssertEqual(remembered(0.54), "Speaker 1")
        XCTAssertEqual(texts([VoiceEvidence(voice: 1, lines: ["this is Sam"])], [sam]), ["Sam Lee?"])
        XCTAssertEqual(texts([VoiceEvidence(voice: 1, lines: said)]), ["Zed?"])
    }

    func testLastOneLeft() {
        let intro = VoiceEvidence(voice: 1, lines: ["I'm Sam"])
        let labels = VoiceNaming.label(evidence: [intro, VoiceEvidence(voice: 2, lines: ["ok"])], candidates: [sam, riley])
        XCTAssertEqual(labels.map(\.text), ["Sam Lee?", "Riley Okafor?"])
        XCTAssertEqual(labels[1].source, .lastOneLeft)
        XCTAssertEqual(texts([intro, VoiceEvidence(voice: 2, lines: []), VoiceEvidence(voice: 3, lines: [])], [sam, riley]),
                       ["Sam Lee?", "Speaker 2", "Speaker 3"])
        XCTAssertEqual(texts([intro, VoiceEvidence(voice: 2, lines: [])], [sam, riley, Invitee(name: "Al", email: nil)]),
                       ["Sam Lee?", "Speaker 2"])
    }

    func testNoDuplicates() {
        let both = [VoiceEvidence(voice: 1, lines: ["Sam here"]), VoiceEvidence(voice: 2, lines: ["Sam here"])]
        XCTAssertEqual(texts(both, [sam]), ["Sam Lee?", "Speaker 2"])
    }

    func testSpeakerText() {
        let labels = [VoiceLabel(voice: 1, name: "Sam Lee", isGuess: true, source: .introduced, text: "Sam Lee?")]
        XCTAssertEqual(VoiceNaming.speakerText(track: "me", voice: nil, labels: labels), "You")
        XCTAssertEqual(VoiceNaming.speakerText(track: "them", voice: 1, labels: labels), "Sam Lee?")
        XCTAssertEqual(VoiceNaming.speakerText(track: "them", voice: 3, labels: labels), "Speaker 3")
        XCTAssertEqual(VoiceNaming.speakerText(track: "them", voice: nil, labels: labels), "Speaker 1")
    }

    func testMeetingVoiceLabels() {
        var lines: [(track: String, voice: Int?, text: String)] =
            [("me", nil, "Hello"), ("them", 1, "This is Sam"), ("them", 2, "Thanks")]
        let made = MeetingVoiceLabels.make(lines: lines, candidates: [sam, riley])
        XCTAssertEqual(made.labels.map(\.text), ["Sam Lee?", "Riley Okafor?"])
        XCTAssertEqual(made.speakers, [MeetingSpeaker(text: "You", isGuess: false),
                                       MeetingSpeaker(text: "Sam Lee?", isGuess: true),
                                       MeetingSpeaker(text: "Riley Okafor?", isGuess: true)])
        lines.append(("them", 3, "Hi"))
        XCTAssertEqual(MeetingVoiceLabels.make(lines: lines, candidates: [sam, riley]).labels.map(\.text),
                       ["Sam Lee?", "Speaker 2", "Speaker 3"])
    }

    func testThresholds() {
        XCTAssertEqual(VoiceNamingThresholds.remembered, 0.70)
        XCTAssertEqual(VoiceNamingThresholds.maybeRemembered, 0.55)
    }
}
