import XCTest

final class BlindTestFailuresMakefileTests: XCTestCase {
    private func loadAppRecipe() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix("test-app:") }) else {
            XCTFail("Expected the Makefile to define a test-app target, but found none")
            return ""
        }
        lines = Array(lines[(start + 1)...])
        var recipe: [String] = []
        for line in lines {
            if line.hasPrefix("\t") { recipe.append(line) } else { break }
        }
        return recipe.joined(separator: "\n")
    }

    func testRecipeReadsTheResultBundleAndPrintsFailingTests() throws {
        let recipe = try loadAppRecipe()
        XCTAssertTrue(recipe.contains("xcrun xcresulttool get test-results tests --path $(BUILD_DIR)/test.xcresult"),
                      "Expected the test-app recipe to read the result bundle with xcresulttool, but it does not:\n\(recipe)")
        XCTAssertTrue(recipe.contains("Failing tests:"),
                      "Expected the test-app recipe to print a 'Failing tests:' line, but it does not:\n\(recipe)")
    }

    func testRecipeEndsWithXcodebuildsExitStatus() throws {
        let recipe = try loadAppRecipe()
        XCTAssertTrue(recipe.contains("status=$$?"),
                      "Expected the test-app recipe to capture xcodebuild's status with status=$$?, but it does not:\n\(recipe)")
        XCTAssertTrue(recipe.contains("exit $$status"),
                      "Expected the test-app recipe to end a failed run with exit $$status, but it does not:\n\(recipe)")
    }

    func testRecipeStillRunsEveryTest() throws {
        let recipe = try loadAppRecipe()
        XCTAssertTrue(recipe.contains("$(XCODEBUILD_DEV) -quiet test"),
                      "Expected the test-app recipe to still run xcodebuild test, but it does not:\n\(recipe)")
        for word in ["-only-testing", "-skip-testing"] {
            XCTAssertFalse(recipe.contains(word), "Expected no \(word) filter in the test-app recipe, but found one")
        }
        // Must hold alongside the new behaviour, so the test fails on main for the right reason.
        XCTAssertTrue(recipe.contains("Failing tests:"),
                      "Expected the recipe to report failing tests while still running all tests, but it has no such report")
    }
}
