import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindAppModelCheckTests: IsolatedDefaultsTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("BlindCheck-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeModel() -> AppModel {
        let model = AppModel.test(meetings: MeetingsModel(store: MeetingStore(root: root)))
        let lines = [
            TranscriptLine(startMs: 0, endMs: 500, track: .me, text: "Hello"),
            TranscriptLine(startMs: 1000, endMs: 1500, track: .them, text: "I'm Sam", speakerNumber: 1),
            TranscriptLine(startMs: 2000, endMs: 2500, track: .them, text: "Right", speakerNumber: 2),
            TranscriptLine(startMs: 3000, endMs: 3500, track: .them, text: "More from two", speakerNumber: 2),
        ]
        let speakers = [MeetingSpeaker.voice(id: "me", isMe: true), MeetingSpeaker.voice(id: "1", name: "Sam", isGuess: true),
                        MeetingSpeaker.voice(id: "2", number: 2)]
        model.meetings.upsert(MeetingRecord(id: "m1", eventID: "e1", title: "Sync", start: Date(timeIntervalSince1970: 1000),
                                            end: Date(timeIntervalSince1970: 2000), lines: lines, isFinal: true, speakers: speakers))
        return model
    }

    private func stored() -> MeetingRecord? { MeetingStore(root: root).load().first { $0.id == "m1" } }

    func testOpenCheckSetsSheetAndOpensMeetings() {
        let model = makeModel()
        var opened = 0
        model.presentMeetings = { opened += 1 }
        model.openCheck(meetingID: "m1")
        XCTAssertEqual(model.checkSheetMeetingID, "m1", "Expected the sheet to be set for the meeting")
        XCTAssertEqual(model.meetings.selectedID, "m1", "Expected the meeting to be selected")
        XCTAssertEqual(opened, 1, "Expected the Meetings window to be opened")
    }

    func testClosingSheetChangesNothing() {
        let model = makeModel()
        let before = model.speakers(meetingID: "m1")
        model.openCheck(meetingID: "m1")
        model.closeCheck()
        XCTAssertNil(model.checkSheetMeetingID, "Expected the sheet to be closed")
        XCTAssertEqual(model.speakers(meetingID: "m1"), before, "Expected closing to change no speaker or label")
        XCTAssertEqual(stored()?.speakers, before, "Expected the stored speakers to stay as they were")
        XCTAssertEqual(PersonNames(stored()?.speakers), [], "Expected no user-set name stored")
    }

    func testConfirmingOneRowStoresOnlyThatName() {
        let model = makeModel()
        model.confirmSpeaker("1", meetingID: "m1")
        let after = stored()?.speakers ?? []
        let sam = after.first { $0.id == "1" }
        XCTAssertEqual(sam?.label, "Sam", "Expected 'Sam?' to become 'Sam' in the store")
        XCTAssertEqual(sam?.isUserSet, true, "Expected the confirmed name to be user set")
        XCTAssertEqual(after.first { $0.id == "2" }?.label, "Speaker 2", "Expected the other row to stay as it was")
        XCTAssertEqual(after.first { $0.id == "2" }?.isUserSet, false)
    }

    func testPickedNameAppliesToAllLinesAndSurvivesReload() {
        let model = makeModel()
        model.nameSpeaker("2", as: "Riley", meetingID: "m1")
        model.meetings.selectedID = "m1"
        let shown = model.meetings.content(dateFormatter: { _ in "" }).transcriptLines.map(\.speaker.text)
        XCTAssertEqual(shown, ["You", "Sam?", "Riley", "Riley"], "Expected every line of the voice to show the picked name")
        let reread = stored()
        XCTAssertEqual(reread?.speakers?.first { $0.id == "2" }?.label, "Riley", "Expected the name to still be there after reading the store again")
        XCTAssertEqual(reread?.speakers?.first { $0.id == "2" }?.isUserSet, true)
        XCTAssertEqual(MeetingStore(root: root).knownNames(), ["Riley"], "Expected the picked name among the known names")
    }

    private func PersonNames(_ s: [MeetingSpeaker]?) -> [String] { (s ?? []).filter(\.isUserSet).map(\.label) }
}
