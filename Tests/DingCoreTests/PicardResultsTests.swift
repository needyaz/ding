import Foundation
import XCTest

/// Every test target writes picard-results.tsv (one line a test, also when tests fail), and `make test-apple` prints its
/// parts and runs the MCP smoke test against the Release app test-bundle built. Checked by running the real targets with
/// stub tools (swift, deno, xcodegen, xcodebuild, xcrun, the MCP helper) on a scratch build folder. The inner runs get no
/// PICARD_LOG_DIR (their made-up results must not land in the real results file) and never run `make test` itself.
final class PicardResultsTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var scratch: URL!
    private var stubs: URL!

    private var logs: URL { scratch.appendingPathComponent("build/logs") }
    private var resultsFile: URL { logs.appendingPathComponent("picard-results.tsv") }

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("picard-results-\(UUID().uuidString)")
        stubs = scratch.appendingPathComponent("bin")
        for dir in [stubs!, logs] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try stub("xcodegen", "exit 0\n")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: helpers

    @discardableResult
    private func stub(_ name: String, _ body: String) throws -> String {
        let url = stubs.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private struct Run { var status: Int32; var out: String }

    /// `make <target>` in the app's folder, with the scratch build folder and the stubs; `tests` is PICARD_TESTS (nil: unset).
    private func make(_ target: String, tests: String? = nil, swift: String = "/usr/bin/false") throws -> Run {
        var env = ProcessInfo.processInfo.environment
        for key in ["PICARD_LOG_DIR", "PICARD_TESTS", "MAKEFLAGS", "MFLAGS", "MAKELEVEL", "MAKEOVERRIDES"] {
            env.removeValue(forKey: key)
        }
        if let tests { env["PICARD_TESTS"] = tests }
        env["PATH"] = stubs.path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/make")
        p.arguments = ["--no-print-directory", target, "BUILD_DIR=\(scratch.appendingPathComponent("build").path)",
                       "XCODEGEN=\(stubs.appendingPathComponent("xcodegen").path)",
                       "DENO=\(stubs.appendingPathComponent("deno").path)", "SWIFT=\(swift)", "DEADLINE=120"]
        p.currentDirectoryURL = root
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let deadline = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 300, execute: deadline)
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        deadline.cancel()
        return Run(status: p.terminationStatus, out: String(decoding: out, as: UTF8.self))
    }

    /// The lines of the results file, each as [status, file, name].
    private func results() -> [[String]] {
        guard let text = try? String(contentsOf: resultsFile, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    private func hasLine(_ status: String, _ file: String, _ name: String) -> Bool {
        results().contains { $0.count == 3 && $0[0] == status && $0[1] == file && $0[2].hasSuffix(name) }
    }

    /// A deno that passes every `deno run` (listing checks, bundle check) unless its script matches `failRun`, and whose
    /// `deno test` writes `report` (nil: dies without writing one) to --junit-path and exits 1.
    private func stubDeno(report: String?, failRun: String = "no-such-script") throws {
        let write = report.map { "cat > \"$out\" <<'XML'\n\($0)\nXML\n" } ?? ""
        try stub("deno", #"""
        case "$1" in
          run) case "$*" in *\#(failRun)*) exit 1;; esac; exit 0;;
          test) for a in "$@"; do case "$a" in --junit-path=*) out=${a#--junit-path=};; esac; done
        \#(write)    exit 1;;
        esac
        exit 2

        """#)
    }

    private let denoReport = """
    <?xml version="1.0" encoding="UTF-8"?>
    <testsuites name="deno test" tests="3" failures="1" errors="0" time="0.002">
        <testsuite name="./scripts/listing_metadata_test.ts" tests="3" disabled="1" errors="0" failures="1">
            <testcase name="keeps the limits" classname="./scripts/listing_metadata_test.ts" time="0.000" line="1" col="6">
            </testcase>
            <testcase name="fails &lt;here&gt;" classname="./scripts/listing_metadata_test.ts" time="0.000" line="2" col="6">
                <failure message="Uncaught Error: no">Error: no</failure>
            </testcase>
            <testcase name="skipped one" classname="./scripts/listing_metadata_test.ts" time="0.000" line="3" col="6">
                <skipped/>
            </testcase>
        </testsuite>
    </testsuites>
    """

    /// xcodebuild: build-for-testing leaves the test bundle, the Release build leaves Ding.app with a stub MCP helper.
    /// Every call is recorded in xcodebuild.txt.
    private func stubXcodebuild() throws {
        let helper = try stub("ding-mcp-stub", #"""
        cat >/dev/null
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","serverInfo":{"name":"ding-stub","version":"9"}}}'
        echo '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"get_next_meeting"}]}}'

        """#)
        try stub("xcodebuild", #"""
        echo "$*" >> '\#(scratch.appendingPathComponent("xcodebuild.txt").path)'
        dd=; prev=
        for a in "$@"; do [ "$prev" = -derivedDataPath ] && dd=$a; prev=$a; done
        case "$*" in
          *build-for-testing*) mkdir -p "$dd/Build/Products/Debug/DingTests.xctest";;
          *Release*) h="$dd/Build/Products/Release/Ding.app/Contents/Helpers"; mkdir -p "$h"; cp '\#(helper)' "$h/ding-mcp";;
        esac
        exit 0

        """#)
    }

    /// `xcrun xctest` prints `log` and exits with `code`.
    private func stubXctest(_ log: String, code: Int) throws {
        try stub("xcrun", "[ \"$1\" = xctest ] || exit 2\ncat <<'LOG'\n\(log)\nLOG\nexit \(code)\n")
    }

    private let flash = "testFlashWindowsCoverEveryScreenAndIgnoreTheMouse"
    private let noDisplay = "testAlertsAreBuiltWithoutAnyRealDisplay"
    private let multi = "testTakeoverCanBeBuiltForAMultiDisplaySetup"

    // MARK: test-core

    func testCoreWritesALineForEachTestAlsoWhenOneFails() throws {
        let swift = try stub("swift", #"""
        echo "Test Case '-[DingCoreTests.CountdownTests testCountdownText]' started."
        echo "Test Case '-[DingCoreTests.CountdownTests testCountdownText]' passed (0.001 seconds)."
        echo "Test Case '-[DingCoreTests.CountdownTests testCountdownNextChange]' started."
        echo "Test Case '-[DingCoreTests.CountdownTests testCountdownNextChange]' failed (0.002 seconds)."
        exit 1

        """#)
        let r = try make("test-core", swift: swift)
        XCTAssertNotEqual(r.status, 0, r.out)
        XCTAssertTrue(r.out.contains("FAIL:"), r.out)
        XCTAssertTrue(hasLine("passed", "Tests/DingCoreTests/CountdownTests.swift", "CountdownTests/testCountdownText"), "\(results())")
        XCTAssertTrue(hasLine("failed", "Tests/DingCoreTests/CountdownTests.swift", "CountdownTests/testCountdownNextChange"), "\(results())")
    }

    func testCoreGivesListedTestsALineWhenItRunsNothing() throws {
        // Only an app test is listed: test-core runs nothing, and the listed test is "did not run".
        let app = "DingTests/AlertControllerTests.swift::AlertControllerTests/\(noDisplay)"
        var r = try make("test-core", tests: app)
        XCTAssertEqual(r.status, 0, r.out)
        XCTAssertEqual(results(), [["did not run", "DingTests/AlertControllerTests.swift", "AlertControllerTests/\(noDisplay)"]])

        // An entry that matches nothing fails the step, and still gets its line.
        try FileManager.default.removeItem(at: resultsFile)
        r = try make("test-core", tests: "Tests/DingCoreTests/CountdownTests.swift::CountdownTests/testNoSuchThing")
        XCTAssertNotEqual(r.status, 0, r.out)
        XCTAssertEqual(results(), [["did not run", "Tests/DingCoreTests/CountdownTests.swift", "CountdownTests/testNoSuchThing"]])
    }

    // MARK: test-listing

    func testListingWritesTheDenoTestsEvenAfterAFailedListingCheck() throws {
        try stubDeno(report: denoReport, failRun: "listing_metadata.ts")
        let r = try make("test-listing")
        XCTAssertNotEqual(r.status, 0, r.out)
        XCTAssertTrue(r.out.contains("FAIL: listing/metadata.json"), r.out)
        let file = "scripts/listing_metadata_test.ts"
        XCTAssertEqual(results(), [["passed", file, "keeps the limits"], ["failed", file, "fails <here>"], ["did not run", file, "skipped one"]])
    }

    func testListingDeletesAnOldReportAndFillsListedTestsWhenDenoDies() throws {
        try denoReport.write(to: logs.appendingPathComponent("test-listing.xml"), atomically: true, encoding: .utf8)
        try stubDeno(report: nil)
        let r = try make("test-listing")
        XCTAssertNotEqual(r.status, 0, r.out)
        XCTAssertEqual(results(), [], "lines of an old report must not be written again")

        // Narrowed: deno test is skipped, the listed test still gets its line.
        let r2 = try make("test-listing", tests: "Tests/DingCoreTests/CountdownTests.swift::CountdownTests/testCountdownText")
        XCTAssertEqual(r2.status, 0, r2.out)
        XCTAssertEqual(results(), [["did not run", "Tests/DingCoreTests/CountdownTests.swift", "CountdownTests/testCountdownText"]])
    }

    // MARK: test and test-apple

    /// `make test` cannot be run from here; its recipe is checked to run both steps the way test-apple runs its parts,
    /// which testAppleRunsEveryPartAfterAFailureAndTheSmokeTestOnTheReleaseApp runs for real.
    func testMakeTestRunsEachStepEvenWhenAnEarlierOneFails() throws {
        let makefile = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)
        let lines = makefile.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("test:") }, "a test target")
        XCTAssertEqual(lines[start].trimmingCharacters(in: .whitespaces), "test:", "steps as prerequisites stop at the first failure")
        let recipe = lines[(start + 1)...].prefix { $0.hasPrefix("\t") }.joined(separator: "\n")
        XCTAssertTrue(recipe.contains("rm -f $(LOG_DIR)/picard-results.tsv"), recipe)
        for step in ["test-core", "test-listing"] {
            XCTAssertTrue(recipe.contains("$(MAKE) --no-print-directory \(step) || rc=1;"), recipe)
        }
        XCTAssertTrue(recipe.contains("exit $$rc"), recipe)
    }

    func testAppleRunsEveryPartAfterAFailureAndTheSmokeTestOnTheReleaseApp() throws {
        try "stale\tline\tfrom before\n".write(to: resultsFile, atomically: true, encoding: .utf8)
        try stubDeno(report: nil)
        try stubXcodebuild()
        try stubXctest("""
        Test Case '-[DingTests.AlertControllerTests \(noDisplay)]' started.
        Test Case '-[DingTests.AlertControllerTests \(noDisplay)]' passed (0.001 seconds).
        Test Case '-[DingTests.AlertControllerTests \(flash)]' started.
        Test Case '-[DingTests.AlertControllerTests \(flash)]' failed (0.001 seconds).
        Executed 2 tests, with 1 failure (0 unexpected) in 0.002 (0.002) seconds
        """, code: 1)
        let r = try make("test-apple")
        XCTAssertNotEqual(r.status, 0, "a failed app test fails test-apple: \(r.out)")
        XCTAssertTrue(r.out.contains("FAIL: the app tests failed"), r.out)

        let parts = r.out.components(separatedBy: "\n").filter { $0.hasPrefix("picard part: ") }
        XCTAssertEqual(parts, ["picard part: test-app", "picard part: test-bundle", "picard part: mcp-smoke"], r.out)
        let smoke = try XCTUnwrap(r.out.range(of: "picard part: mcp-smoke"), r.out)
        XCTAssertTrue(r.out[smoke.upperBound...].contains("server: ding-stub 9"), "the smoke test talks to the Release app's helper: \(r.out)")
        XCTAssertTrue(r.out.contains("tools:  get_next_meeting"), r.out)

        let builds = try String(contentsOf: scratch.appendingPathComponent("xcodebuild.txt"), encoding: .utf8)
        XCTAssertEqual(builds.components(separatedBy: "\n").filter { $0.contains("-configuration Release") }.count, 1,
                       "one Release build, made by test-bundle: \(builds)")

        XCTAssertEqual(results(), [
            ["passed", "DingTests/AlertControllerTests.swift", "AlertControllerTests/\(noDisplay)"],
            ["failed", "DingTests/AlertControllerTests.swift", "AlertControllerTests/\(flash)"],
        ], "the old results file is deleted, then the app tests are written")
    }

    func testANarrowedAppleRunSkipsTheBundleAndSmokeAndFillsListedTests() throws {
        try stubDeno(report: nil)
        try stubXcodebuild()
        try stubXctest("""
        Test Case '-[DingTests.AlertControllerTests \(noDisplay)]' started.
        Test Case '-[DingTests.AlertControllerTests \(noDisplay)]' passed (0.001 seconds).
        Executed 1 test, with 0 failures (0 unexpected) in 0.001 (0.001) seconds
        """, code: 0)
        let tests = ["DingTests/AlertControllerTests.swift::AlertControllerTests/\(noDisplay)",
                     "DingTests/AlertControllerTests.swift::AlertControllerTests/\(multi)"].joined(separator: "\n")
        let r = try make("test-apple", tests: tests)
        XCTAssertEqual(r.status, 0, r.out)
        let parts = r.out.components(separatedBy: "\n").filter { $0.hasPrefix("picard part: ") }
        XCTAssertEqual(parts, ["picard part: test-app", "picard part: test-bundle", "picard part: mcp-smoke"], r.out)
        XCTAssertFalse(r.out.contains("server:"), "no smoke test in a narrowed run: \(r.out)")
        let builds = (try? String(contentsOf: scratch.appendingPathComponent("xcodebuild.txt"), encoding: .utf8)) ?? ""
        XCTAssertFalse(builds.contains("-configuration Release"), "no Release build in a narrowed run: \(builds)")
        XCTAssertTrue(hasLine("passed", "DingTests/AlertControllerTests.swift", "AlertControllerTests/\(noDisplay)"), "\(results())")
        XCTAssertTrue(hasLine("did not run", "DingTests/AlertControllerTests.swift", "AlertControllerTests/\(multi)"), "\(results())")
        XCTAssertEqual(results().count, 2, "\(results())")
    }
}
