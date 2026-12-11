import XCTest

/// The README and the App Store listing both say that Ding transcribes meetings.
final class BlindTranscribeCopyTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func readme() -> [String] {
        guard let text = try? String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8) else {
            XCTFail("Expected README.md to be readable")
            return []
        }
        return text.components(separatedBy: "\n")
    }

    private func section(_ title: String) -> String {
        let lines = readme()
        guard let start = lines.firstIndex(of: title) else { return "" }
        var out: [String] = []
        for line in lines[(start + 1)...] {
            if line.hasPrefix("## ") { break }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    private func en() -> [String: Any] {
        let url = root.appendingPathComponent("listing/metadata.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let locs = json["localizations"] as? [String: Any],
              let en = locs["en-US"] as? [String: Any] else {
            XCTFail("Expected listing/metadata.json to hold localizations.en-US")
            return [:]
        }
        return en
    }

    func testReadmeFirstParagraphMentionsTranscripts() {
        let lines = readme()
        guard let h = lines.firstIndex(where: { $0.hasPrefix("# Ding") }) else {
            XCTFail("Expected a '# Ding' heading in README.md"); return
        }
        var para: [String] = []
        for line in lines[(h + 1)...] {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if para.isEmpty { continue } else { break }
            }
            para.append(line)
        }
        let text = para.joined(separator: " ").lowercased()
        XCTAssertTrue(text.contains("transcribe") || text.contains("transcript"),
                      "Expected the README's first paragraph to mention transcribing, got: \(text)")
    }

    func testReadmeFeaturesDescribeTranscribing() {
        let features = section("## Features")
        for word in ["transcri", "Meetings", "You", "Accessibility", "GitHub download"] {
            XCTAssertTrue(features.contains(word), "Expected the README Features section to contain '\(word)', but it does not")
        }
    }

    func testReadmeRequirementsStateTranscribingNeeds() {
        let req = section("## Requirements")
        XCTAssertTrue(req.contains("14.4"), "Expected the README Requirements to state macOS 14.4, but it does not")
        XCTAssertTrue(req.contains("Apple silicon"), "Expected the README Requirements to state Apple silicon, but it does not")
    }

    func testListingSubtitleNamesTranscripts() {
        let sub = en()["subtitle"] as? String ?? ""
        XCTAssertTrue(sub.lowercased().contains("transcript"), "Expected the subtitle to name transcripts, got '\(sub)'")
        XCTAssertLessThanOrEqual(sub.count, 30, "Expected the subtitle at most 30 characters, got \(sub.count)")
    }

    func testListingDescriptionHasTranscribeSection() {
        let e = en()
        let desc = e["description"] as? String ?? ""
        XCTAssertTrue(desc.contains("TRANSCRIBE YOUR MEETINGS"), "Expected a TRANSCRIBE YOUR MEETINGS section in the description, but it is missing")
        XCTAssertTrue(desc.contains("MEETING NOTES"), "Expected the description to keep its MEETING NOTES section")
        XCTAssertFalse(desc.contains("Accessibility"), "Expected the description not to mention Accessibility")
        XCTAssertLessThanOrEqual(desc.count, 4000, "Expected the description at most 4000 characters, got \(desc.count)")
        XCTAssertEqual(e["name"] as? String, "Ding: Meeting Countdown", "Expected the listing name to stay unchanged")
    }
}
