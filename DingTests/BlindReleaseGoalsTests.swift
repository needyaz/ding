import XCTest

/// The app tests run in the app's sandbox and cannot start make, so these read the release goals from the
/// repository's own Makefiles, the way BlindTestFailuresMakefileTests does.
final class BlindReleaseGoalsTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func read(_ path: String) -> String {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }

    private var makefiles: String { read("Makefile") + "\n" + read("make/store.mk") }

    /// Header and recipe lines of every goal whose name contains `needle` (so `_download-macos` helpers count too).
    private func goalText(_ needle: String) -> String {
        var out: [String] = []
        var inGoal = false
        for line in makefiles.components(separatedBy: "\n") {
            if line.hasPrefix("\t") {
                if inGoal { out.append(line) }
                continue
            }
            if line.hasPrefix("#") || line.isEmpty { continue }
            if let colon = line.firstIndex(of: ":"), !line.hasPrefix(" ") {
                let name = String(line[..<colon])
                inGoal = name.contains(needle) && !name.contains("=") && !name.contains("$")
                if inGoal { out.append(line) }
            } else {
                inGoal = false
            }
        }
        return out.joined(separator: "\n")
    }

    func testDownloadMacosGoalBuildsAndWritesTheZipWithoutPublishing() {
        let goal = goalText("download-macos")
        XCTAssertFalse(goal.isEmpty, "Expected the Makefile to define a download-macos goal, but found none")
        XCTAssertTrue(goal.contains("RELEASE_ARTIFACT"),
                      "Expected download-macos to write its zip to RELEASE_ARTIFACT, but the goal never mentions it:\n\(goal)")
        XCTAssertTrue(goal.contains("RELEASE_VERSION"),
                      "Expected download-macos to use RELEASE_VERSION as the marketing version, but the goal never mentions it")
        XCTAssertTrue(goal.contains("RELEASE_KIT") && goal.contains("RELEASE_BUILD"),
                      "Expected download-macos to refuse on an empty RELEASE_KIT or a RELEASE_BUILD that is not the commit count")
        XCTAssertFalse(goal.contains("git pull"), "Expected download-macos never to pull, but it runs git pull")
        XCTAssertFalse(goal.contains("git push"), "Expected download-macos never to push, but it runs git push")
        XCTAssertFalse(goal.contains("make pull") || goal.contains("-pull") || goal.contains(" pull"),
                       "Expected download-macos never to run the pull goal, but it does")
        let words = goal.components(separatedBy: CharacterSet.alphanumerics.inverted)
        XCTAssertFalse(words.contains("gh"), "Expected download-macos to make no gh call, but the goal names gh:\n\(goal)")
    }

    func testStoreMacosGoalRunsTheStoreScriptAndNeverBuildsOrUploads() {
        let goal = goalText("store-macos")
        XCTAssertFalse(goal.isEmpty, "Expected the Makefile to define a store-macos goal, but found none")
        XCTAssertTrue(goal.contains("scripts/store_release.ts"),
                      "Expected store-macos to run scripts/store_release.ts, but the goal does not:\n\(goal)")
        XCTAssertTrue(goal.contains("STORE_ACTION"), "Expected store-macos to pass STORE_ACTION to the script, but it does not")
        let lower = goal.lowercased()
        for word in ["archive", "export", "upload", "git pull", "git push"] {
            XCTAssertFalse(lower.contains(word), "Expected store-macos to contain no '\(word)', but the goal does:\n\(goal)")
        }
    }

    func testStoreScriptExistsWithTheActionRunnerAndStoreInterface() {
        let script = read("scripts/store_release.ts")
        XCTAssertFalse(script.isEmpty, "Expected scripts/store_release.ts to exist, but it is missing or empty")
        XCTAssertTrue(script.contains("export async function runStoreAction") || script.contains("export function runStoreAction"),
                      "Expected scripts/store_release.ts to export runStoreAction, but it does not")
        XCTAssertTrue(script.contains("export interface Store"), "Expected scripts/store_release.ts to export the Store interface")
        for action in ["show", "version", "whats_new", "listing", "screenshots", "previews", "subscriptions", "settings", "submit", "go_live"] {
            XCTAssertTrue(script.contains(action), "Expected the store script to handle the '\(action)' action, but it never names it")
        }
        XCTAssertTrue(script.contains("STORE_RESULT"), "Expected the show action to print a STORE_RESULT line, but the script never does")
    }

    func testDistributionGuideExplainsBothGoals() {
        let doc = read("DISTRIBUTION.md")
        XCTAssertTrue(doc.contains("download-macos"), "Expected DISTRIBUTION.md to explain make download-macos, but it does not mention it")
        XCTAssertTrue(doc.contains("store-macos"), "Expected DISTRIBUTION.md to explain make store-macos, but it does not mention it")
    }
}
