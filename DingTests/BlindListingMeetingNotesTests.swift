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
