import XCTest

final class BlindProjectSpecExcludesTests: XCTestCase {
    private func dingTestsTargetLines() throws -> [String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0 == "  DingTests:" }) else {
            XCTFail("Expected project.yml to define a DingTests target, but found none")
            return []
        }
        var block: [String] = []
        for line in lines[(start + 1)...] {
            if line.hasPrefix("    ") || line.trimmingCharacters(in: .whitespaces).isEmpty { block.append(line) } else { break }
        }
        return block
    }

    func testDingTestsTargetExcludesTheMakefileTestCopyAndVoices() throws {
        let block = try dingTestsTargetLines()
        let joined = block.joined(separator: "\n")
        XCTAssertTrue(joined.contains("      - path: DingTests\n        excludes:\n          - BlindTestFailuresMakefileTests.swift\n          - Voices\n"),
                      "Expected the DingTests sources to be '- path: DingTests' with the excludes BlindTestFailuresMakefileTests.swift and Voices, but found:\n\(joined)")
        let excludeItems = block.filter { $0.hasPrefix("          - ") }
        XCTAssertEqual(excludeItems, ["          - BlindTestFailuresMakefileTests.swift", "          - Voices"],
                       "Expected exactly two excluded entries in the DingTests target, but found: \(excludeItems)")
    }

    func testDingTestsTargetHasNoOtherExclusionKeys() throws {
        let block = try dingTestsTargetLines()
        let keys = block.filter { $0.contains("excludes:") || $0.contains("exclude:") || $0.contains("includes:") }
        XCTAssertEqual(keys.count, 1,
                       "Expected a single 'excludes:' key in the DingTests target, but found \(keys.count): \(keys)")
    }
}
