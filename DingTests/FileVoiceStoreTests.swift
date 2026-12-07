import XCTest
import DingCore
@testable import Ding

/// The voice file on a fresh temporary folder.
@MainActor
final class FileVoiceStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DingVoiceTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private var file: URL { root.appendingPathComponent("Voices/voices.json") }

    func testSaveThenLoadGivesTheSameLibrary() throws {
        var library = VoiceLibrary()
        library.rememberNamed(name: "Sam", print: VoicePrint(values: [1, 0]), lineCount: 2, meetingID: "a",
                              meetingEnd: Date(timeIntervalSince1970: 0), sample: "hi")
        let store = FileVoiceStore(root: root)
        try store.save(library)
        XCTAssertEqual(FileVoiceStore(root: root).load(), library)
    }

    func testAMissingOrCorruptFileLoadsEmpty() throws {
        XCTAssertEqual(FileVoiceStore(root: root).load(), VoiceLibrary())
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(FileVoiceStore(root: root).load(), VoiceLibrary())
    }

    func testEraseLeavesNothingBehind() throws {
        let store = FileVoiceStore(root: root)
        try store.save(VoiceLibrary())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try store.erase()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try store.erase()
    }
}
