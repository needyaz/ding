import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindVoiceMemoryAppTests: IsolatedDefaultsTestCase {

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
