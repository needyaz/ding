import XCTest

/// DISTRIBUTION.md is public, so it may show placeholders and setting names but nothing private.
/// Read from the repository the way BlindReleaseGoalsTests does.
final class BlindDistributionGuidePublicTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func read(_ path: String) -> String {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }

    private var guide: String { read("DISTRIBUTION.md") }

    private func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    func testKeySettingsShowOnlyPlaceholders() {
        let text = guide
        XCTAssertFalse(text.isEmpty, "Expected DISTRIBUTION.md at the repository root to be readable, but it was empty or missing")
        let keyIds = matches("ASC_KEY_ID=\"([^\"]*)\"", in: text)
        XCTAssertFalse(keyIds.isEmpty, "Expected the setup example to export ASC_KEY_ID, but no such line was found")
        for line in keyIds {
            XCTAssertTrue(line.dropFirst("ASC_KEY_ID=\"".count).dropLast().allSatisfy { $0 == "X" },
                          "Expected the ASC_KEY_ID example to be only X characters, but found: \(line)")
        }
        for line in matches("ASC_ISSUER_ID=\"([^\"]*)\"", in: text) {
            XCTAssertTrue(line.dropFirst("ASC_ISSUER_ID=\"".count).dropLast().allSatisfy { $0 == "x" || $0 == "-" },
                          "Expected the ASC_ISSUER_ID example to be only x and hyphens, but found: \(line)")
        }
        for name in matches("AuthKey_[A-Za-z0-9]+\\.p8", in: text) {
            let id = name.dropFirst("AuthKey_".count).dropLast(".p8".count)
            XCTAssertTrue(id.allSatisfy { $0 == "X" }, "Expected any key file name to have only X as its ID, but found: \(name)")
        }
        XCTAssertTrue(matches("/(Users|home)/[A-Za-z0-9._-]+", in: text).isEmpty,
                      "Expected no absolute home path in the guide, but found: \(matches("/(Users|home)/[A-Za-z0-9._-]+", in: text))")
        XCTAssertTrue(matches("AuthKey_[^\\s\"`]*\\.p8", in: text).allSatisfy { _ in
            text.contains("$HOME/.secrets/AuthKey_") || text.contains("~/.secrets/AuthKey_") }, "Expected the key file path to start with $HOME or ~")
    }

    func testNoContactDetailsOrSecretsInTheGuide() {
        let text = guide
        XCTAssertFalse(text.isEmpty, "Expected DISTRIBUTION.md to be readable, but it was empty or missing")
        XCTAssertTrue(matches("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", in: text).isEmpty,
                      "Expected no email address in the guide, but found one")
        XCTAssertTrue(matches("\\+?\\d[\\d ()-]{8,}\\d", in: text).isEmpty,
                      "Expected no phone number in the guide, but found: \(matches("\\+?\\d[\\d ()-]{8,}\\d", in: text))")
        for name in ["FIRST_NAME", "LAST_NAME", "PHONE", "EMAIL"] {
            XCTAssertTrue(matches("REVIEW_CONTACT_\(name)\\s*=", in: text).isEmpty,
                          "Expected REVIEW_CONTACT_\(name) to be named without a value, but the guide assigns one")
        }
        XCTAssertFalse(text.contains("-----BEGIN"), "Expected no PEM block in the guide, but found -----BEGIN")
        XCTAssertTrue(matches("[A-Za-z0-9+/]{40,}={0,2}", in: text.replacingOccurrences(of: "/", with: " ")).isEmpty,
                      "Expected no long encoded key or certificate data in the guide, but found some")
        XCTAssertTrue(matches("(?i)(password|passwd|token|secret)\\s*[=:]\\s*[\"']?[A-Za-z0-9]{6,}", in: text).isEmpty,
                      "Expected no password or token value in the guide, but found one")
    }

    func testEveryMakeGoalInTheGuideExists() {
        let text = guide
        XCTAssertFalse(text.isEmpty, "Expected DISTRIBUTION.md to be readable, but it was empty or missing")
        let defined = read("Makefile") + "\n" + read("make/store.mk")
        var goals = Set<String>()
        for line in defined.components(separatedBy: "\n") {
            if line.hasPrefix("\t") || line.hasPrefix(" ") || line.hasPrefix("#") { continue }
            if line.hasPrefix(".PHONY:") {
                line.dropFirst(7).split(separator: " ").forEach { goals.insert(String($0)) }
            } else if let colon = line.firstIndex(of: ":"), !line.contains("=") {
                String(line[..<colon]).split(separator: " ").forEach { goals.insert(String($0)) }
            }
        }
        var named = Set<String>()
        for line in text.components(separatedBy: "\n") {
            let noComment = line.components(separatedBy: " # ").first ?? line
            for m in matches("(?<![\\w/.-])make ([a-z][a-z0-9_-]*)(?![\\w/.-])", in: noComment) {
                named.insert(String(m.dropFirst(5)))
            }
        }
        XCTAssertTrue(named.contains("testflight"), "Expected the guide to still document make testflight, but it names: \(named.sorted())")
        XCTAssertTrue(named.contains("release"), "Expected the guide to still document make release, but it names: \(named.sorted())")
        XCTAssertTrue(named.contains("download-macos") && named.contains("store-macos"),
                      "Expected the guide to keep documenting the download-macos and store-macos goals")
        let missing = named.subtracting(goals).sorted()
        XCTAssertTrue(missing.isEmpty, "Expected every make goal named in the guide to exist, but these do not: \(missing)")
    }
}
