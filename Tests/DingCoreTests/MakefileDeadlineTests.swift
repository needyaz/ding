import XCTest

/// Runs the Deno deadline check of scripts/makefile_test.ts against copies of the Makefile.
final class MakefileDeadlineTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Runs only the deadline test on a scratch checkout holding `makefile`; returns whether it passed.
    private func deadlineCheckPasses(makefile: String) throws -> Bool {
        let deno = ["/opt/homebrew/bin/deno", "/usr/local/bin/deno"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let deno else { throw XCTSkip("deno not installed") }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("deadline-\(UUID().uuidString)")
        let scripts = scratch.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.copyItem(at: root.appendingPathComponent("scripts/makefile_test.ts"), to: scripts.appendingPathComponent("makefile_test.ts"))
        try makefile.write(to: scratch.appendingPathComponent("Makefile"), atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: deno)
        process.arguments = ["test", "--allow-read", "--allow-run=make", "--filter", "every wait has a deadline",
                             scripts.appendingPathComponent("makefile_test.ts").path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private func realMakefile() throws -> String {
        try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)
    }

    /// Adds `line` as a recipe line of test-app.
    private func inserting(_ line: String, into makefile: String) -> String {
        let anchor = "test-app: generate\n"
        XCTAssertTrue(makefile.contains(anchor), "the Makefile no longer has the line '\(anchor.dropLast())', so these tests insert nothing")
        return makefile.replacingOccurrences(of: anchor, with: "\(anchor)\t\(line)\n")
    }

    func testRecipeCommentMentioningXcodebuildIsNotAWait() throws {
        let makefile = try inserting("@# Not `xcodebuild test`: a comment, not a command.", into: realMakefile())
        XCTAssertTrue(try deadlineCheckPasses(makefile: makefile))
        XCTAssertTrue(try deadlineCheckPasses(makefile: realMakefile()))
    }

    func testRealWaitWithoutDeadlineStillFails() throws {
        for command in ["@xcodebuild test -scheme Ding", "@xcrun xctest $(UNIT_BUNDLE)"] {
            let makefile = try inserting(command, into: realMakefile())
            XCTAssertFalse(try deadlineCheckPasses(makefile: makefile), command)
        }
    }
}
