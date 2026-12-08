import XCTest

/// The app tests run in the app's sandbox and cannot start make or the compiler, so these read the project
/// spec and the Makefile from the repository, the way BlindReleaseGoalsTests does.
final class BlindBundleRunPathTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func read(_ path: String) -> String {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }

    /// The lines of the Ding target in project.yml (from `  Ding:` up to the next two-space target).
    private func dingTargetLines() -> [String] {
        let lines = read("project.yml").components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "  Ding:") else { return [] }
        var out: [String] = []
        for line in lines[(start + 1)...] {
            if line.hasPrefix("  "), !line.hasPrefix("   "), !line.trimmingCharacters(in: .whitespaces).isEmpty { break }
            out.append(line)
        }
        return out
    }

    /// The key's own line plus the list items under it.
    private func runPathValue(_ lines: [String]) -> String {
        guard let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("LD_RUNPATH_SEARCH_PATHS:") }) else { return "" }
        let indent = lines[i].prefix(while: { $0 == " " }).count
        var out = [lines[i]]
        for line in lines[(i + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lead = line.prefix(while: { $0 == " " }).count
            if trimmed.isEmpty { continue }
            if lead > indent || (lead == indent && trimmed.hasPrefix("-")) { out.append(line) } else { break }
        }
        return out.joined(separator: "\n")
    }

    private func goalText(_ name: String) -> String {
        var out: [String] = []
        var inGoal = false
        for line in read("Makefile").components(separatedBy: "\n") {
            if line.hasPrefix("\t") {
                if inGoal { out.append(line) }
                continue
            }
            if line.hasPrefix("#") || line.isEmpty { continue }
            inGoal = line.hasPrefix(name + ":")
            if inGoal { out.append(line) }
        }
        return out.joined(separator: "\n")
    }

    func testAppRunPathsIncludeTheBundledFrameworksFolder() {
        let value = runPathValue(dingTargetLines())
        XCTAssertFalse(value.isEmpty,
                       "Expected the Ding target in project.yml to set LD_RUNPATH_SEARCH_PATHS, but it sets none")
        XCTAssertTrue(value.contains("@executable_path/../Frameworks"),
                      "Expected the app's run paths to include @executable_path/../Frameworks so it finds its bundled libraries, but they are:\n\(value)")
    }

    func testRunPathIsNotLimitedToOneConfiguration() {
        let text = dingTargetLines().joined(separator: "\n")
        XCTAssertTrue(text.contains("LD_RUNPATH_SEARCH_PATHS"),
                      "Expected the Ding target to set LD_RUNPATH_SEARCH_PATHS for every configuration, but it does not set it")
        guard let r = text.range(of: "LD_RUNPATH_SEARCH_PATHS") else { return }
        let before = text[..<r.lowerBound]
        let baseAt = before.range(of: "      base:", options: .backwards)
        XCTAssertNotNil(baseAt, "Expected LD_RUNPATH_SEARCH_PATHS under the Ding target's settings base, so Release gets it too")
        for other in ["      configs:", "        Release:", "        Debug:"] {
            if let o = before.range(of: other, options: .backwards), let b = baseAt {
                XCTAssertTrue(o.lowerBound < b.lowerBound,
                              "Expected the run path in settings base (all configurations), but it sits under \(other.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    func testMakeTestRunsTheBundleCheckGoal() {
        let header = goalText("test").components(separatedBy: "\n").first ?? ""
        let deps = header.dropFirst("test:".count).split(separator: " ").map(String.init)
        XCTAssertTrue(deps.contains("test-bundle"),
                      "Expected `make test` to depend on test-bundle, but its line is: \(header)")
    }

    func testBundleGoalChecksTheReleaseBuildWithTheScript() {
        let goal = goalText("test-bundle")
        XCTAssertFalse(goal.isEmpty, "Expected the Makefile to define a test-bundle goal, but found none")
        let header = goal.components(separatedBy: "\n").first ?? ""
        XCTAssertTrue(header.contains("generate"), "Expected test-bundle to depend on generate, but its line is: \(header)")
        let makefile = read("Makefile")
        XCTAssertTrue(makefile.contains(".PHONY: test-bundle"), "Expected the Makefile to declare test-bundle as .PHONY, but it does not")
        XCTAssertTrue(makefile.contains("## [Tests]") && makefile.contains("## [Tests]") &&
                      makefile.components(separatedBy: "\n").contains(where: { $0.hasPrefix("test-bundle:") }),
                      "Expected test-bundle to be a documented goal, but it is not")
        XCTAssertTrue(makefile.contains("-configuration Release"),
                      "Expected the Makefile to build the Release configuration for the bundle check, but it never does")
        XCTAssertTrue(goal.contains("CODE_SIGNING_ALLOWED=NO"),
                      "Expected test-bundle to build unsigned (CODE_SIGNING_ALLOWED=NO), but the recipe is:\n\(goal)")
        XCTAssertTrue(goal.contains("-derivedDataPath $(BUILD_DIR)/bundle-check"),
                      "Expected test-bundle to build into $(BUILD_DIR)/bundle-check, but the recipe is:\n\(goal)")
        XCTAssertTrue(goal.contains("scripts/bundle_check.ts"),
                      "Expected test-bundle to run scripts/bundle_check.ts, but the recipe is:\n\(goal)")
        XCTAssertTrue(goal.contains("--allow-run=otool"),
                      "Expected test-bundle to run the script with only --allow-run=otool, but the recipe is:\n\(goal)")
        XCTAssertTrue(goal.contains("Release/Ding.app") || goal.contains("Release/$(APP_NAME).app"),
                      "Expected test-bundle to pass the Release Ding.app to the script, but the recipe is:\n\(goal)")
    }
}
