import XCTest
import SwiftUI
import DingCore
@testable import Ding

/// The voice memory service over in-memory fakes, and how a user reaches it from Settings and the transcript.
@MainActor
final class VoiceMemoryServiceTests: IsolatedDefaultsTestCase {
    private var store: InMemoryVoiceStore!
    private var access: FakeMeetingVoiceAccess!
    private var service: VoiceMemoryService!
    private var clock = Date(timeIntervalSince1970: 100 * 86_400)
    private let ended = Date(timeIntervalSince1970: 99 * 86_400)

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            store = InMemoryVoiceStore()
            access = FakeMeetingVoiceAccess()
            service = VoiceMemoryService(store: store, access: access, preferences: Preferences(), now: { [unowned self] in clock })
        }
    }

    private func summary(_ id: String, _ values: [Float], named: Bool = false, ended: Date? = nil) -> MeetingVoiceSummary {
        MeetingVoiceSummary(voiceID: id, isUserNamed: named, print: VoicePrint(values: values), lineCount: 2,
                            sample: "hello", meetingEnd: ended ?? self.ended)
    }

    private func turnOn(named: Bool = false, unknown: Bool = false) {
        if named { service.setRemember(.named, to: true); service.confirmExplanation() }
        if unknown { service.setRemember(.unknown, to: true); service.confirmExplanation() }
    }

    func testNamedPeopleAreRememberedOnlyWhenTheSwitchIsOn() {
        access.meetings["a"] = [summary("1", [1, 0, 0])]
        access.meetings["b"] = [summary("2", [0.9, 0.436, 0])]
        service.userNamedVoice(meetingID: "a", voiceID: "1", name: "Sam")
        XCTAssertTrue(service.library.voices.isEmpty)
        turnOn(named: true)
        service.userNamedVoice(meetingID: "a", voiceID: "1", name: "Sam")
        service.userNamedVoice(meetingID: "b", voiceID: "2", name: " sam")
        XCTAssertEqual(service.library.voices.count, 1)
        XCTAssertEqual(service.library.voices[0].meetingIDs, ["a", "b"])
        XCTAssertEqual(store.library, service.library)
    }

    func testUnknownVoicesAreStoredOnlyWhenTheSwitchIsOn() {
        access.meetings["a"] = [summary("1", [1, 0, 0]), summary("2", [0, 1, 0], named: true)]
        access.meetings["b"] = [summary("1", [0.8, 0.6, 0])]
        service.meetingEnded(id: "a")
        XCTAssertTrue(service.library.voices.isEmpty)
        turnOn(unknown: true)
        service.meetingEnded(id: "a")
        service.meetingEnded(id: "b")
        XCTAssertEqual(service.library.voices.count, 1)
        XCTAssertEqual(service.library.voices[0].meetingIDs, ["a", "b"])
    }

    func testNamingAnUnknownVoiceRelabelsItsOtherMeetings() {
        turnOn(unknown: true)
        access.meetings["a"] = [summary("3", [1, 0, 0])]
        access.meetings["b"] = [summary("1", [0.9, 0.436, 0])]
        service.meetingEnded(id: "a")
        service.meetingEnded(id: "b")
        service.userNamedVoice(meetingID: "b", voiceID: "1", name: "Sam")
        XCTAssertEqual(access.labelsSet.map(\.meetingID), ["a"])
        XCTAssertEqual(access.labelsSet.map(\.voiceID), ["3"])
        XCTAssertEqual(access.labelsSet.map(\.name), ["Sam"])
        XCTAssertEqual(service.lastNotice, "Sam: updated in 1 past meeting")
        XCTAssertEqual(service.lastNoticeMeetingID, "b")
        XCTAssertEqual(service.library.voices.first?.name, "Sam")
    }

    func testMergingANamedVoiceIntoAnUnknownOneNamesTheUnknownVoicesMeetings() {
        turnOn(named: true, unknown: true)
        access.meetings["n"] = [summary("1", [1, 0, 0])]
        access.meetings["a"] = [summary("7", [0.9, 0.436, 0])]
        service.userNamedVoice(meetingID: "n", voiceID: "1", name: "Sam")
        service.meetingEnded(id: "a")
        let named = service.library.voices.first { $0.isNamed }!
        let unknown = service.library.voices.first { !$0.isNamed }!
        service.merge(named.id, into: unknown.id)
        XCTAssertTrue(access.labelsSet.contains { $0.meetingID == "a" && $0.voiceID == "7" && $0.name == "Sam" })
        XCTAssertTrue(access.labelsSet.contains { $0.meetingID == "n" && $0.name == "Sam" })
    }

    func testHousekeepingRemovesOldSingleMeetingUnknownVoices() {
        turnOn(unknown: true)
        access.meetings["a"] = [summary("1", [1, 0], ended: clock.addingTimeInterval(-91 * 86_400))]
        service.meetingEnded(id: "a")
        XCTAssertTrue(service.library.voices.isEmpty)
        XCTAssertEqual(store.library, VoiceLibrary())
        XCTAssertGreaterThan(store.saves, 0)
    }

    func testForgetAllErasesAndLeavesTranscriptsAlone() {
        turnOn(unknown: true)
        access.meetings["a"] = [summary("1", [1, 0])]
        service.meetingEnded(id: "a")
        XCTAssertEqual(service.library.voices.count, 1)
        service.forgetAll()
        XCTAssertTrue(service.library.voices.isEmpty)
        XCTAssertTrue(store.erased)
        XCTAssertTrue(access.labelsSet.isEmpty)
    }

    func testRenamingAnUnknownVoiceNamesItsMeetings() {
        turnOn(unknown: true)
        access.meetings["a"] = [summary("1", [1, 0])]
        service.meetingEnded(id: "a")
        service.rename(service.library.voices[0].id, to: "Pat")
        XCTAssertEqual(access.labelsSet.map(\.name), ["Pat"])
        service.merge(service.library.voices[0].id, into: service.library.voices[0].id)
        service.delete(service.library.voices[0].id)
        XCTAssertTrue(service.library.voices.isEmpty)
    }

    // MARK: From the app

    func testSwitchesStartOffAndNeedTheExplanation() {
        let model = AppModel.test()
        XCTAssertTrue(model.voiceMemory.store is InMemoryVoiceStore)
        XCTAssertFalse(Preferences().rememberNamedVoices)
        XCTAssertFalse(Preferences().rememberUnknownVoices)
        model.voiceMemory.setRemember(.named, to: true)
        XCTAssertEqual(model.voiceMemory.pendingSwitch, .named)
        XCTAssertFalse(Preferences().rememberNamedVoices)
        model.voiceMemory.cancelExplanation()
        XCTAssertNil(model.voiceMemory.pendingSwitch)
        XCTAssertFalse(Preferences().rememberNamedVoices)
        model.voiceMemory.setRemember(.named, to: true)
        model.voiceMemory.confirmExplanation()
        XCTAssertTrue(Preferences().rememberNamedVoices)
        model.voiceMemory.setRemember(.named, to: false)
        XCTAssertFalse(Preferences().rememberNamedVoices)
    }

    func testNamingASpeakerInTheMeetingsWindowRemembersTheVoice() {
        let fake = FakeMeetingVoiceAccess()
        fake.meetings["m"] = [summary("1", [1, 0])]
        let memory = VoiceMemoryService(store: InMemoryVoiceStore(), access: fake, preferences: Preferences())
        let model = AppModel.test(voiceMemory: memory)
        memory.setRemember(.named, to: true)
        memory.confirmExplanation()
        model.meetings.upsert(MeetingRecord(
            id: "m", eventID: "m", title: "M", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 600),
            lines: [TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "I'm Kim", speakerNumber: 1)], isFinal: true))
        _ = model.speakers(meetingID: "m")  // names derived from the lines never reach the memory
        XCTAssertTrue(memory.library.voices.isEmpty)
        model.nameSpeaker("1", as: "Sam", meetingID: "m")
        XCTAssertEqual(memory.library.voices.map(\.name), ["Sam"])
    }

    func testRememberedNamesLabelLaterMeetings() {
        let access = FakeMeetingVoiceAccess()
        access.meetings["old"] = [summary("1", [1, 0])]
        turnOn(named: true)
        let seeded = VoiceMemoryService(store: InMemoryVoiceStore(), access: access, preferences: Preferences())
        seeded.userNamedVoice(meetingID: "old", voiceID: "1", name: "Sam")
        XCTAssertEqual(seeded.library.voices.count, 1)
        let store = InMemoryVoiceStore()
        store.library = seeded.library
        let known = AppModel.test(voiceMemory: VoiceMemoryService(store: store, access: FakeMeetingVoiceAccess(), preferences: Preferences()))
        known.meetings.upsert(MeetingRecord(
            id: "new", eventID: "new", title: "N", start: Date(), end: Date(),
            lines: [TranscriptLine(startMs: 0, endMs: 3000, track: .them, text: "hello", speakerNumber: 1,
                                   prints: [VoicePrint(values: [1, 0])])], isFinal: true))
        XCTAssertEqual(known.speakers(meetingID: "new").first?.label, "Sam")
    }

    func testTheVoicesTabIsReachableFromSettings() {
        XCTAssertEqual(SettingsTab.allCases.count, 8)
        XCTAssertEqual(SettingsTab.allCases.last, .notes)
        let model = AppModel.test()
        for tab in [SettingsTab.voices, .notes] {
            let host = NSHostingView(rootView: SettingsView(model: model, initialTab: tab, helperPath: .some(nil)))
            host.frame = NSRect(x: 0, y: 0, width: 480, height: 440)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
    }

    func testTheVoicesViewsBuild() {
        var library = VoiceLibrary()
        library.rememberNamed(name: "Sam", print: VoicePrint(values: [1, 0]), lineCount: 2, meetingID: "a", meetingEnd: ended, sample: "hi")
        library.rememberUnknown(print: VoicePrint(values: [0, 1]), lineCount: 2, meetingID: "b", meetingEnd: ended, sample: "yo")
        let full = InMemoryVoiceStore()
        full.library = library
        full.library.rememberUnknown(print: VoicePrint(values: [0.9, 0.436]), lineCount: 1, meetingID: "c", meetingEnd: ended, sample: nil)
        for store in [InMemoryVoiceStore(), full] {
            let view = VoicesSettingsView(service: VoiceMemoryService(store: store, access: FakeMeetingVoiceAccess(), preferences: Preferences()))
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 480, height: 440)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
        let explanation = NSHostingView(rootView: VoiceMemoryExplanationView(onTurnOn: {}, onCancel: {}))
        explanation.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(explanation.fittingSize.height, 0)
    }
}
