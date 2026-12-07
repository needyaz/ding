import XCTest
@testable import DingCore

final class VoiceNamingThresholdsTests: DingCoreTestCase {
    func testValues() {
        XCTAssertEqual(VoiceNamingThresholds.remembered, 0.70)
        XCTAssertEqual(VoiceNamingThresholds.maybeRemembered, 0.55)
    }

    func testThresholdNumbersAppearOnlyInVoiceNaming() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/DingCore")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "VoiceNaming.swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("0.55") || line.contains("0.70") {
                // Only the unrelated merge constant may mention such numbers.
                XCTAssertTrue(line.contains("mergeSimilarity"),
                              "\(file.lastPathComponent): \(line)")
            }
        }
    }
}
