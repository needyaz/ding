import Foundation
import XCTest

/// The store screenshots and their website copies (`make screenshots`, `make site-shots`). Host-only: reads the repository's files.
final class SiteShotsTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private var shotsDir: URL { root.appendingPathComponent("listing/screenshots/en-US") }
    /// The scenes of the screenshot mode, in store order: every one must be rendered and committed.
    private let scenes = ["01_menu-bar", "02_meetings", "03_full-screen", "04_notifications", "05_calendars", "06_ai-access", "07_meeting-notes"]

    private func committedPNGs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: shotsDir.path).filter { $0.hasSuffix(".png") }.sorted()
    }

    private func matches(_ pattern: String, in text: String) -> [String] {
        let re = try! NSRegularExpression(pattern: pattern)
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { String(text[Range($0.range(at: 1), in: text)!]) }
    }

    private func big(_ d: Data, _ o: Int) -> Int { d[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } }

    private func webpWidth(_ d: Data) -> Int? {
        guard d.count > 30, String(decoding: d[0..<4], as: UTF8.self) == "RIFF", String(decoding: d[8..<12], as: UTF8.self) == "WEBP" else { return nil }
        let b = [UInt8](d)
        switch String(decoding: b[12..<16], as: UTF8.self) {
        case "VP8 ": return Int(b[26]) | Int(b[27] & 0x3F) << 8
        case "VP8L": return (Int(b[21]) | Int(b[22] & 0x3F) << 8) + 1
        case "VP8X": return (Int(b[24]) | Int(b[25]) << 8 | Int(b[26]) << 16) + 1
        default: return nil
        }
    }

    // MARK: criterion 1

    func testTheScreenshotModeHasTheSevenScenesInOrder() throws {
        let src = try String(contentsOf: root.appendingPathComponent("Ding/Screenshots/ScreenshotScenes.swift"), encoding: .utf8)
        let names = matches(#"ScreenshotScene\(name: "([^"]+)""#, in: src)
        XCTAssertEqual(names, scenes)
        XCTAssertTrue(src.contains("preferences(.aiAccess"), "the AI Access tab is shown")
        XCTAssertTrue(src.contains("MeetingsView(model: model)"), "the meeting notes view is shown")
    }

    func testSettingsHasEightTabsAndAIAccessThreeSwitches() throws {
        let settings = try String(contentsOf: root.appendingPathComponent("Ding/SettingsView.swift"), encoding: .utf8)
        let line = try XCTUnwrap(settings.split(separator: "\n").first { $0.contains("case general") })
        XCTAssertEqual(line.split(separator: ",").count, 8)
        let tab = try String(contentsOf: root.appendingPathComponent("Ding/AssistantsTab.swift"), encoding: .utf8)
        XCTAssertEqual(tab.components(separatedBy: "Toggle(").count - 1, 3)
    }

    func testCommittedScreenshotsAreMacAppStoreSizedPNGs() throws {
        let names = try committedPNGs()
        XCTAssertEqual(names, scenes.map { $0 + ".png" }, "one committed PNG per scene, rendered by make screenshots")
        for name in names {
            let d = try Data(contentsOf: shotsDir.appendingPathComponent(name))
            XCTAssertEqual(Array(d.prefix(4)), [0x89, 0x50, 0x4E, 0x47], name)
            XCTAssertEqual(big(d, 16), 2880, name)
            XCTAssertEqual(big(d, 20), 1800, name)
        }
    }

    // MARK: criteria 2 and 3

    func testSiteShotsMakesOneWebPPerCommittedPNGWithTheRightWidth() throws {
        let pngs = try committedPNGs().map { String($0.dropLast(4)) }
        XCTAssertEqual(pngs, scenes, "the website gets a copy of every scene")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("site-shots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try "stale".write(to: out.appendingPathComponent("stale.txt"), atomically: true, encoding: .utf8)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["make", "--no-print-directory", "-C", root.path, "site-shots", "SITE_SHOTS_OUT=\(out.path)"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, log)

        let files = try FileManager.default.contentsOfDirectory(atPath: out.path).sorted()
        XCTAssertEqual(files, pngs.map { $0 + ".webp" }, "one WebP per PNG and nothing else")
        for f in files {
            XCTAssertEqual(webpWidth(try Data(contentsOf: out.appendingPathComponent(f))), 1280, f)
        }
    }

    func testSiteShotsRefusesToEmptyAFolderHoldingTheScreenshots() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["sh", root.appendingPathComponent("scripts/site_shots.sh").path, shotsDir.path, root.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        XCTAssertNotEqual(p.terminationStatus, 0, log)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shotsDir.appendingPathComponent("01_menu-bar.png").path))
    }
}
