import XCTest

/// `make unsigned-macos` builds an unsigned Release archive Picard can sign. Checked with a dry run: nothing is built.
final class UnsignedMacosMakeTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func dryRun(out: String = "/tmp/picard-out-test", build: String = "4242") throws -> (status: Int32, text: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/make")
        p.arguments = ["-n", "unsigned-macos", "PICARD_OUT_DIR=\(out)", "PICARD_BUILD_NUMBER=\(build)"]
        p.currentDirectoryURL = root
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func testTargetArchivesUnsignedWithTheBuildNumber() throws {
        let (status, text) = try dryRun()
        XCTAssertEqual(status, 0, "Expected `make -n unsigned-macos` to find the target, got: \(text)")
        XCTAssertTrue(text.contains("xcodebuild archive"), "Expected an xcodebuild archive command, got: \(text)")
        XCTAssertTrue(text.contains("-archivePath \"/tmp/picard-out-test/app.xcarchive\""), "Expected the archive at PICARD_OUT_DIR/app.xcarchive, got: \(text)")
        XCTAssertTrue(text.contains("CODE_SIGNING_ALLOWED=NO"), "Expected CODE_SIGNING_ALLOWED=NO, got: \(text)")
        XCTAssertTrue(text.contains("CURRENT_PROJECT_VERSION=4242"), "Expected the build number 4242, got: \(text)")
        XCTAssertTrue(text.contains("-configuration Release"), "Expected a Release archive, got: \(text)")
        XCTAssertTrue(text.contains("TeamIdentifierPrefix=46XLY7Y9P8."), "Expected the team prefix set explicitly, got: \(text)")
        XCTAssertFalse(text.contains("-allowProvisioningUpdates"), "Expected no provisioning or key use, got: \(text)")
    }

    func testDerivedDataStaysOutsideTheOutputFolder() throws {
        let (_, text) = try dryRun()
        XCTAssertTrue(text.contains("-derivedDataPath build/unsigned"), "Expected derived data under build/unsigned, got: \(text)")
        XCTAssertFalse(text.contains("-derivedDataPath /tmp/picard-out-test"), "Expected no derived data in PICARD_OUT_DIR, got: \(text)")
    }

    func testMarketingVersionIsAbove1_0_18() throws {
        let (_, text) = try dryRun()
        let re = try NSRegularExpression(pattern: #"MARKETING_VERSION=(\d+)\.(\d+)\.(\d+)"#)
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range) else { return XCTFail("Expected a MARKETING_VERSION, got: \(text)") }
        let parts = (1...3).map { Int(String(text[Range(m.range(at: $0), in: text)!]))! }
        XCTAssertTrue(parts.lexicographicallyPrecedes([1, 0, 18]) == false && parts != [1, 0, 18], "Expected a version above 1.0.18, got \(parts)")
    }

    func testChecksTheOutputFolderIsSet() throws {
        let (_, text) = try dryRun(out: "")
        XCTAssertTrue(text.contains("PICARD_OUT_DIR is empty"), "Expected the empty-folder check, got: \(text)")
    }
}
