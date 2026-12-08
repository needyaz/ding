import XCTest

/// The app tests read the App Store listing from the repository, the way BlindReleaseGoalsTests reads the Makefiles.
final class BlindListingMeetingNotesTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func loadListing() -> (en: [String: Any], review: [String: Any]) {
        let url = root.appendingPathComponent("listing/metadata.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let locs = json["localizations"] as? [String: Any],
              let en = locs["en-US"] as? [String: Any] else {
            XCTFail("Expected listing/metadata.json to hold localizations.en-US, but it could not be read")
            return ([:], [:])
        }
        return (en, json["review"] as? [String: Any] ?? [:])
    }

    func testPromotionalTextKeywordsAndReviewNotesAreTheNewWording() {
        let (en, review) = loadListing()
        XCTAssertEqual(en["promotionalText"] as? String,
                       "Your next meeting, counted down and one click away. Transcribe it and get a transcript made on your Mac. No account, no network, no ads.",
                       "Expected the promotional text to mention recording a meeting, but it differs")
        XCTAssertEqual(en["keywords"] as? String,
                       "meeting,notes,transcript,transcribe,calendar,countdown,menubar,join,reminder,alert,agenda,video call",
                       "Expected the keywords to include the meeting-notes words, but they differ")
        let notes = """
        Ding is a menu bar app with no Dock icon: look for the bell at the top right of the screen. No account or sign-in is needed, and Ding makes no network connections (it has no network entitlement).

        CALENDAR: on first launch it asks for Calendar access. Please choose Full Access. Add an event that starts in a few minutes and has a Zoom or Google Meet link in its location or notes; it appears in the menu bar with a countdown.

        MEETING NOTES (needs Apple silicon and macOS 14.4 or later): while an event is on, or in the 15 minutes before it, open Ding's menu and click "Transcribe this meeting". macOS asks for the microphone, system audio recording and speech recognition. Speak, or play speech on the Mac, then click "Stop transcribing" and open "Meetings…" to read the transcript. Transcribing starts only from that button unless automatic transcribing is turned on. The audio is a temporary file that is deleted once the transcript is done; the transcript stays on the Mac. Speech recognition runs on the device, and the voice model that tells speakers apart is bundled in the app. Remembering voices across meetings is off until turned on in Preferences, Notes. The audio capture is done by a helper inside the app (Ding.app/Contents/Helpers/ding-recorder).

        AI ACCESS: an optional Preferences tab lets an MCP client connect through a helper in the app (Ding.app/Contents/Helpers/ding-mcp). All three switches are off by default.
        """
        XCTAssertEqual(review["notes"] as? String, notes, "Expected the review notes to describe meeting notes, but they differ")
    }

    func testDescriptionHasTheMeetingNotesPartsInOrderAndDropsTheOldClaim() {
        let (en, _) = loadListing()
        let desc = en["description"] as? String ?? ""
        XCTAssertFalse(desc.contains("Ding reads your calendar on your Mac and nothing else"),
                       "Expected the description to drop the 'nothing else' claim, but it is still there")
        let parts = desc.components(separatedBy: "\n\n")
        let heads = parts.map { $0.components(separatedBy: "\n").first ?? "" }
        XCTAssertEqual(Array(heads.suffix(5)),
                       ["YOUR CALENDARS, YOUR RULES", "MEETING NOTES", "PRIVATE BY DESIGN", "AI ACCESS (OPTIONAL)",
                        "Voice separation uses TitaNet Large by NVIDIA, licensed under CC BY 4.0 (creativecommons.org/licenses/by/4.0/), converted to ONNX with no other changes."],
                       "Expected the description to end with calendars, meeting notes, private, AI access and the TitaNet credit, in that order")
        XCTAssertEqual(parts.first, "Ding puts your next meeting in the menu bar, counts down to it, and joins it in one click. If you want, it also writes the meeting down for you, on your Mac.",
                       "Expected the description to open with the new first paragraph")
        let meetingNotes = "MEETING NOTES\nClick Transcribe this meeting and Ding writes down what is said, with your lines marked You and the other voices told apart. Read it afterwards under Meetings. Name a speaker, and if you turn it on, Ding remembers that voice next time.\nNothing is transcribed unless you click or turn on automatic transcribing. Ding captures your microphone and the sound your Mac is playing, deletes the audio once the transcript is done, and keeps the transcript on your Mac. Tell the others that you are transcribing, and follow the law where you and they are.\nMeeting notes need macOS 14.4 or later and a Mac with Apple silicon. Transcription uses Apple's on-device speech recognition and needs your language available on your Mac."
        XCTAssertTrue(parts.contains(meetingNotes), "Expected the exact MEETING NOTES part in the description, but it is missing or different")
        XCTAssertTrue(parts.contains("PRIVATE BY DESIGN\nYour calendar, transcripts and voice prints stay on your Mac. There is no account, no analytics, no ads and no network access at all. The only way any of it goes further is through an AI assistant that you connect and allow."),
                      "Expected the new PRIVATE BY DESIGN part, but it is missing or different")
        XCTAssertTrue(parts.contains("AI ACCESS (OPTIONAL)\nIf you use an AI assistant that supports MCP, you can let it ask for your next meeting, open one for you, or read your recorded meetings with their invitees and transcripts. Each has its own switch, all off until you turn them on. It never sees notes, locations or meeting links."),
                      "Expected the new AI ACCESS part, but it is missing or different")
    }

    func testFieldsStayWithinAppleLimits() {
        let (en, review) = loadListing()
        let promo = en["promotionalText"] as? String ?? ""
        let keywords = en["keywords"] as? String ?? ""
        let desc = en["description"] as? String ?? ""
        let notes = review["notes"] as? String ?? ""
        XCTAssertTrue(promo.contains("Transcribe it"), "Expected the new promotional text mentioning recording, but it is missing")
        XCTAssertLessThanOrEqual(promo.count, 170, "Expected promotional text at most 170 characters, got \(promo.count)")
        XCTAssertTrue(keywords.hasPrefix("meeting,notes,transcript"), "Expected the new keywords, but they differ")
        XCTAssertLessThanOrEqual(keywords.count, 100, "Expected keywords at most 100 characters, got \(keywords.count)")
        XCTAssertFalse(keywords.contains(", "), "Expected no space after a comma in the keywords")
        XCTAssertTrue(desc.contains("MEETING NOTES"), "Expected the description to have a MEETING NOTES part before checking its size")
        XCTAssertLessThanOrEqual(desc.count, 4000, "Expected description at most 4000 characters, got \(desc.count)")
        XCTAssertTrue(notes.contains("Transcribe this meeting"), "Expected review notes to describe recording before checking their size")
        XCTAssertLessThanOrEqual(notes.count, 4000, "Expected review notes at most 4000 characters, got \(notes.count)")
    }
}
