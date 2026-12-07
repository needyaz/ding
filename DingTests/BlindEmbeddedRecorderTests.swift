import XCTest
@testable import Ding

final class BlindEmbeddedRecorderTests: XCTestCase {
    func testRecorderHelperIsEmbeddedAndExecutable() {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ding-recorder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                      "Expected the recorder helper at Contents/Helpers/ding-recorder in the app, but no file is there")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: url.path),
                      "Expected the recorder helper to be executable, but it is not")
    }

    func testRecorderLicenceShipsInBundle() throws {
        let url = Bundle.main.url(forResource: "yogurt-MIT", withExtension: "txt", subdirectory: "Licenses")
        XCTAssertNotNil(url, "Expected Licenses/yogurt-MIT.txt in the app resources, but it was not found")
        guard let url else { return }
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("Copyright (c) 2026 Frigade"),
                      "Expected the shipped licence to carry Frigade's copyright line, but it does not")
    }
}
