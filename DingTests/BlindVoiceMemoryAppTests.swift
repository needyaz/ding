import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindVoiceMemoryAppTests: IsolatedDefaultsTestCase {
    func testSwitchesDefaultOffAndServiceUsesInMemoryStore() {
        let model = AppModel.test(calendar: FakeCalendar())
        let prefs = Preferences()
        XCTAssertFalse(prefs.rememberNamedVoices, "'Remember voices of named people' should start off")
        XCTAssertFalse(prefs.rememberUnknownVoices, "'Remember unknown voices' should start off")
        XCTAssertTrue(model.voiceMemory.store is InMemoryVoiceStore, "a test model should keep voices in memory only")
    }

    func testTurningSwitchOnNeedsConfirmation() {
        let model = AppModel.test(calendar: FakeCalendar())
        let prefs = Preferences()
        model.voiceMemory.setRemember(.named, to: true)
        XCTAssertEqual(model.voiceMemory.pendingSwitch, .named, "turning a switch on should show the explanation first")
        XCTAssertFalse(prefs.rememberNamedVoices, "the switch must stay off until 'Turn on'")
        model.voiceMemory.cancelExplanation()
        XCTAssertNil(model.voiceMemory.pendingSwitch)
        XCTAssertFalse(prefs.rememberNamedVoices, "'Cancel' should leave the switch off")
        model.voiceMemory.setRemember(.unknown, to: true)
        model.voiceMemory.confirmExplanation()
        XCTAssertTrue(prefs.rememberUnknownVoices, "'Turn on' should turn the switch on")
        XCTAssertFalse(prefs.rememberNamedVoices)
        model.voiceMemory.setRemember(.unknown, to: false)
        XCTAssertFalse(prefs.rememberUnknownVoices, "turning off should take effect at once")
    }

    func testExplanationAndTextAreExact() {
        XCTAssertEqual(VoiceMemoryText.explanation, "Ding keeps a voice print, a list of numbers made from how a voice sounds, for each person. Voice prints stay on this Mac, are never sent anywhere, and are not audio. You can delete them at any time in Settings, Voices.")
        XCTAssertEqual(VoiceMemoryText.updatedNotice(name: "Sam", meetings: 4), "Sam: updated in 4 past meetings")
        XCTAssertNil(VoiceMemoryText.updatedNotice(name: "Sam", meetings: 0))
        XCTAssertEqual(VoiceMemoryText.forgetPrompt(count: 1), "Forget 1 voice? This cannot be undone.")
        XCTAssertEqual(VoiceMemoryText.meetingCount(3), "3 meetings")
    }

    func testLibraryMergesNamesCaseInsensitivelyAndExpiresUnknown() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        var lib = VoiceLibrary()
        lib.rememberNamed(name: "Sam", print: VoicePrint(values: [1, 0]), lineCount: 3, meetingID: "A", meetingEnd: end, sample: nil)
        lib.rememberNamed(name: " sam ", print: VoicePrint(values: [0, 1]), lineCount: 1, meetingID: "B", meetingEnd: end, sample: nil)
        XCTAssertEqual(lib.voices.count, 1)
        XCTAssertEqual(lib.voices[0].print.values, [0.75, 0.25])
        lib.rememberUnknown(print: VoicePrint(values: [1, 0]), lineCount: 1, meetingID: "C", meetingEnd: end.addingTimeInterval(-91 * 86400), sample: nil)
        lib.expire(now: end)
        XCTAssertEqual(lib.voices.count, 1, "the 91 day old unknown voice should expire and the named one stay")
    }
}
