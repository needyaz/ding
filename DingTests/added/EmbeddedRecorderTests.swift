import XCTest
@testable import Ding

final class EmbeddedRecorderTests: XCTestCase {
    func testRecorderHelperIsEmbeddedAndExecutable() {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ding-recorder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: url.path))
    }

    func testRecorderLicenceShipsInTheBundle() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "yogurt-MIT", withExtension: "txt", subdirectory: "Licenses"))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("Copyright (c) 2026 Frigade"))
    }
}
