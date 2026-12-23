import XCTest

/// PICARD_TESTS narrows `make test-core` and `make test-app` to the named tests (scripts/picard_tests.sh), and an entry that
/// matches nothing fails with a FAIL: line. Checked with the helper on a scratch tree, and with a stub `swift` for the Makefile.
/// Nothing here builds anything or runs `make test`.
final class PicardTestsFilterTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("picard-tests-\(UUID().uuidString)")
        for dir in ["Tests/DingCoreTests", "DingTests/added"] {
            try FileManager.default.createDirectory(at: scratch.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try write("Tests/DingCoreTests/FooTests.swift", """
        import XCTest
        final class FooTests: XCTestCase {
            func testBar() {}
            func testBaz() {}
        }
        final class OtherTests: XCTestCase {
            func testQux() {}
        }
        """)
        try write("Tests/DingCoreTests/Fixtures.swift", "struct Fixture {}\n")
        try write("DingTests/AppThingTests.swift", "final class AppThingTests: IsolatedDefaultsTestCase {\n    func testApp() {}\n}\n")
        try write("DingTests/added/AddedTests.swift", "final class AddedTests: XCTestCase {\n    func testAdded() {}\n}\n")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func write(_ path: String, _ text: String) throws {
        try text.write(to: scratch.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    private struct Result { var status: Int32; var out: String; var err: String }

    private func run(_ executable: String, _ args: [String], env: [String: String], dir: URL? = nil) throws -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.currentDirectoryURL = dir
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        let o = Pipe(), e = Pipe()
        p.standardOutput = o
        p.standardError = e
        try p.run()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        let err = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Result(status: p.terminationStatus, out: String(decoding: out, as: UTF8.self), err: String(decoding: err, as: UTF8.self))
    }

    /// The helper, run on the scratch tree with `tests` as PICARD_TESTS (nil: unset).
    private func helper(_ mode: String, _ tests: String?) throws -> Result {
        var env = ["PICARD_ROOT": scratch.path]
        env["PICARD_TESTS"] = tests ?? ""
        return try run("/bin/sh", [root.appendingPathComponent("scripts/picard_tests.sh").path, mode], env: env)
    }

    func testUnsetOrBlankSelectsEverything() throws {
        for value in [nil, "", "  \n \n"] {
            for mode in ["swift", "xctest"] {
                let r = try helper(mode, value)
                XCTAssertEqual(r.status, 0, "\(mode) \(String(describing: value))")
                XCTAssertEqual(r.out, "", "no filter means the full suite")
            }
        }
    }

    func testFileSelectsItsClassesForSwiftTest() throws {
        let r = try helper("swift", "Tests/DingCoreTests/FooTests.swift")
        XCTAssertEqual(r.status, 0, r.err)
        XCTAssertEqual(r.out, "--filter '^DingCoreTests[.]FooTests/' --filter '^DingCoreTests[.]OtherTests/'\n")
    }

    func testSingleTestSelectsOnlyThatTest() throws {
        let r = try helper("swift", "Tests/DingCoreTests/FooTests.swift::FooTests/testBar")
        XCTAssertEqual(r.status, 0, r.err)
        XCTAssertEqual(r.out, "--filter '^DingCoreTests[.]FooTests/testBar$'\n")
        let c = try helper("swift", "Tests/DingCoreTests/FooTests.swift::OtherTests")
        XCTAssertEqual(c.out, "--filter '^DingCoreTests[.]OtherTests/'\n")
    }

    func testAppEntriesGoToXctestAndNotToSwiftTest() throws {
        let tests = "DingTests/AppThingTests.swift::AppThingTests/testApp\nDingTests/added/AddedTests.swift\nTests/DingCoreTests/FooTests.swift::FooTests/testBaz"
        let app = try helper("xctest", tests)
        XCTAssertEqual(app.status, 0, app.err)
        XCTAssertEqual(app.out, "AppThingTests/testApp,AddedTests\n")
        let core = try helper("swift", tests)
        XCTAssertEqual(core.out, "--filter '^DingCoreTests[.]FooTests/testBaz$'\n")
    }

    func testEntriesForTheOtherRunnerOnlyMeanNothingToRun() throws {
        let r = try helper("swift", "DingTests/AppThingTests.swift")
        XCTAssertEqual(r.status, 3)
        XCTAssertEqual(r.out, "")
        XCTAssertEqual(try helper("xctest", "Tests/DingCoreTests/FooTests.swift").status, 3)
    }

    func testMissingOrUnmatchedEntriesFailWithAFailLine() throws {
        let bad = [
            "Tests/DingCoreTests/Nope.swift",
            "DingTests/Nope.swift",
            "Tests/DingCoreTests/FooTests.swift::FooTests/testMissing",
            "Tests/DingCoreTests/FooTests.swift::MissingTests",
            "Tests/DingCoreTests/Fixtures.swift",
            "README.md",
            "Tests/../Makefile",
        ]
        for entry in bad {
            for mode in ["swift", "xctest"] {
                let r = try helper(mode, entry)
                XCTAssertEqual(r.status, 1, "\(mode): \(entry)")
                XCTAssertTrue(r.err.hasPrefix("FAIL:"), "\(mode): \(entry): \(r.err)")
                XCTAssertEqual(r.out, "", "nothing is selected after a bad entry")
            }
        }
    }

    func testOneBadEntryFailsEvenAmongGoodOnes() throws {
        // The bad entry is for the other runner: it must still fail, not be skipped.
        let r = try helper("swift", "Tests/DingCoreTests/FooTests.swift\nDingTests/Nope.swift")
        XCTAssertEqual(r.status, 1)
        XCTAssertTrue(r.err.contains("FAIL:"), r.err)
    }

    // MARK: the Makefile, with a stub swift

    /// `make test-core` with a stub `swift` that records its arguments; returns the arguments it got (nil: never called).
    private func makeTestCore(_ tests: String?) throws -> (result: Result, swiftArgs: String?) {
        let stub = scratch.appendingPathComponent("swift-stub.sh")
        let record = scratch.appendingPathComponent("swift-args.txt")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(record.path)'\n".write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        var env = ["PICARD_LOG_DIR": scratch.appendingPathComponent("logs").path]
        env["PICARD_TESTS"] = tests ?? ""
        let r = try run("/usr/bin/make", ["test-core", "SWIFT=\(stub.path)"], env: env, dir: root)
        return (r, try? String(contentsOf: record, encoding: .utf8))
    }

    func testMakeTestCoreRunsOnlyTheNamedTests() throws {
        let (r, args) = try makeTestCore("Tests/DingCoreTests/CountdownTests.swift::CountdownTests/testCountdownText")
        XCTAssertEqual(r.status, 0, r.out + r.err)
        XCTAssertEqual(args, "test\n--filter\n^DingCoreTests[.]CountdownTests/testCountdownText$\n")
    }

    func testMakeTestCoreUnsetRunsTheFullSuite() throws {
        let (r, args) = try makeTestCore(nil)
        XCTAssertEqual(r.status, 0, r.out + r.err)
        XCTAssertEqual(args, "test\n")
    }

    func testMakeTestCoreFailsLoudlyAndRunsNothingForAnUnknownTest() throws {
        let (r, args) = try makeTestCore("Tests/DingCoreTests/CountdownTests.swift::CountdownTests/testNoSuchThing")
        XCTAssertNotEqual(r.status, 0)
        XCTAssertTrue((r.out + r.err).contains("FAIL:"), r.out + r.err)
        XCTAssertNil(args, "no suite may run when an entry is unmatched")
    }

    func testMakeTestCoreRunsNothingWhenOnlyAppTestsAreNamed() throws {
        let (r, args) = try makeTestCore("DingTests/AppModelCheckTests.swift")
        XCTAssertEqual(r.status, 0, r.out + r.err)
        XCTAssertNil(args, "an app test must not make swift test run an unrelated suite")
    }
}
