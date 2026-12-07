import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindVoiceMemoryServiceTests: IsolatedDefaultsTestCase {
    private var store: InMemoryVoiceStore!
    private var access: FakeMeetingVoiceAccess!
    private var prefs: Preferences!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            store = InMemoryVoiceStore()
            access = FakeMeetingVoiceAccess()
            prefs = Preferences()
        }
    }

    private func makeService() -> VoiceMemoryService {
        VoiceMemoryService(store: store, access: access, preferences: prefs, now: { [now] in now })
    }

    private func summary(_ id: String, _ values: [Float], end: Date? = nil) -> MeetingVoiceSummary {
        MeetingVoiceSummary(voiceID: id, isUserNamed: false, print: VoicePrint(values: values), lineCount: 4,
                            sample: "hello there", meetingEnd: end ?? now)
    }

    func testNamingStoresNothingWhenSettingIsOff() {
        access.meetings["A"] = [summary("s1", [1, 0, 0])]
        let service = makeService()
        service.userNamedVoice(meetingID: "A", voiceID: "s1", name: "Sam")
        XCTAssertTrue(service.library.voices.isEmpty, "with 'Remember voices of named people' off, nothing should be stored, but the library has \(service.library.voices.count) voices")
    }

    func testNamingTwiceInTwoMeetingsUpdatesOneNamedVoice() {
        prefs.rememberNamedVoices = true
        access.meetings["A"] = [summary("s1", [1, 0, 0])]
        access.meetings["B"] = [summary("s9", [0.8, 0.6, 0])]
        let service = makeService()
        service.userNamedVoice(meetingID: "A", voiceID: "s1", name: "Sam")
        service.userNamedVoice(meetingID: "B", voiceID: "s9", name: "sam")
        XCTAssertEqual(service.library.voices.count, 1, "naming the same person in two meetings should leave one voice")
        XCTAssertEqual(service.library.voices.first?.name, "Sam")
        XCTAssertEqual(service.library.voices.first?.meetingIDs, ["A", "B"])
        XCTAssertEqual(service.library.voices.first?.lineCount, 8)
    }

    func testUnknownVoicesStoredOnlyWhenSettingIsOn() {
        access.meetings["A"] = [summary("s1", [1, 0, 0])]
        let off = makeService()
        off.meetingEnded(id: "A")
        XCTAssertTrue(off.library.voices.isEmpty, "with 'Remember unknown voices' off nothing should be stored")

        prefs.rememberUnknownVoices = true
        access.meetings["B"] = [summary("s2", [0.8, 0.6, 0])]
        let on = makeService()
        on.meetingEnded(id: "A")
        on.meetingEnded(id: "B")
        XCTAssertEqual(on.library.voices.count, 1, "a voice at 0.8 similarity in a second meeting should link to the first unknown voice")
        XCTAssertEqual(on.library.voices.first?.meetingIDs, ["A", "B"])
        XCTAssertNil(on.library.voices.first?.name)
    }

    func testNamingUnknownVoiceRelabelsEarlierMeetingAndSetsNotice() {
        prefs.rememberUnknownVoices = true
        prefs.rememberNamedVoices = true
        access.meetings["A"] = [summary("a1", [1, 0, 0])]
        access.meetings["B"] = [summary("b1", [0.8, 0.6, 0])]
        let service = makeService()
        service.meetingEnded(id: "A")
        service.meetingEnded(id: "B")
        service.userNamedVoice(meetingID: "B", voiceID: "b1", name: "Sam")
        XCTAssertEqual(access.labelsSet.count, 1, "exactly the other meeting should be relabelled")
        XCTAssertEqual(access.labelsSet.first?.meetingID, "A")
        XCTAssertEqual(access.labelsSet.first?.voiceID, "a1")
        XCTAssertEqual(access.labelsSet.first?.name, "Sam")
        XCTAssertEqual(service.lastNotice, "Sam: updated in 1 past meeting")
        XCTAssertEqual(service.library.voices.count, 1)
        XCTAssertEqual(service.library.voices.first?.name, "Sam")
    }

    func testHousekeepingRemovesOldSingleMeetingUnknownVoiceAndSaves() {
        let old = RememberedVoice(name: nil, print: VoicePrint(values: [1, 0, 0]), lineCount: 2, meetingIDs: ["A"],
                                  lastMeetingEnd: now.addingTimeInterval(-91 * 86400))
        store.library = VoiceLibrary(voices: [old])
        let service = makeService()
        XCTAssertEqual(service.library.voices.count, 1, "the library should be loaded from the store at start")
        let before = store.saves
        service.housekeeping()
        XCTAssertTrue(service.library.voices.isEmpty, "an unknown voice last heard 91 days ago should be removed")
        XCTAssertGreaterThan(store.saves, before, "housekeeping should save the library")
    }

    func testForgetAllEmptiesErasesAndKeepsTranscriptNames() {
        let v = RememberedVoice(name: "Sam", print: VoicePrint(values: [1, 0, 0]), lineCount: 2, meetingIDs: ["A"], lastMeetingEnd: now)
        store.library = VoiceLibrary(voices: [v])
        let service = makeService()
        service.forgetAll()
        XCTAssertTrue(service.library.voices.isEmpty, "forget all should empty the library")
        XCTAssertTrue(store.erased, "forget all should erase the stored file")
        XCTAssertTrue(access.labelsSet.isEmpty, "forgetting must not rewrite any transcript line")
    }

    func testRenameAndMergeAndDeleteAndForgetUnknown() {
        let a = RememberedVoice(name: nil, print: VoicePrint(values: [1, 0, 0]), lineCount: 1, meetingIDs: ["A"], lastMeetingEnd: now)
        let b = RememberedVoice(name: "Pat", print: VoicePrint(values: [0, 1, 0]), lineCount: 1, meetingIDs: ["B"], lastMeetingEnd: now)
        let c = RememberedVoice(name: nil, print: VoicePrint(values: [0, 0, 1]), lineCount: 1, meetingIDs: ["C"], lastMeetingEnd: now)
        access.meetings["A"] = [summary("a1", [1, 0, 0])]
        store.library = VoiceLibrary(voices: [a, b, c])
        let service = makeService()
        service.rename(a.id, to: "Sam")
        XCTAssertEqual(service.library.voices.first?.name, "Sam")
        XCTAssertEqual(access.labelsSet.first?.meetingID, "A", "renaming an unknown voice should relabel its meetings")
        service.merge(a.id, into: b.id)
        XCTAssertEqual(service.library.voices.count, 2)
        service.forgetUnknown()
        XCTAssertEqual(service.library.voices.map(\.id), [b.id], "only the named voice should remain")
        service.delete(b.id)
        XCTAssertTrue(service.library.voices.isEmpty)
    }
}
