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
        // The only lines allowed to hold the numbers: the declarations of CalendarColor.gray and mergeSimilarity.
        let declarations = [
            "Models.swift": "public static let gray = CalendarColor(red: 0.55, green: 0.55, blue: 0.55)",
            "Voices.swift": "public static let mergeSimilarity = 0.70",
        ]
        for file in files {
            let exempt = declarations[file.lastPathComponent]
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            let text = lines.filter { line in !(exempt.map { line.contains($0) } ?? false) }.joined(separator: "\n")
            for value in numericValues(in: text) where abs(value - 0.55) < 0.0001 || abs(value - 0.70) < 0.0001 {
                XCTFail("\(file.lastPathComponent) holds the threshold value \(value)")
            }
        }
    }

    /// Every number literal in the text, with a literal fraction such as `11 / 20` read as its quotient.
    private func numericValues(in text: String) -> [Double] {
        let number = #"(?<![\w.])(\d+(?:\.\d+)?|\.\d+)"#
        let pattern = number + #"(?:\s*/\s*"# + number + #")?"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let whole = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: whole).compactMap { m in
            func part(_ n: Int) -> Double? {
                Range(m.range(at: n), in: text).flatMap { Double(text[$0]) }
            }
            guard let a = part(1) else { return nil }
            if let b = part(2), b != 0 { return a / b }
            return a
        }
    }
}
