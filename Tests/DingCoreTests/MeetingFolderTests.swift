import XCTest
@testable import DingCore

final class MeetingFolderTests: DingCoreTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testFolderName() {
        XCTAssertEqual(MeetingFiles.folderName(forEventID: "AB12:cd@1800000000"), "AB12_cd_1800000000")
        XCTAssertEqual(MeetingFiles.folderName(forEventID: ""), "meeting")
        XCTAssertEqual(MeetingFiles.folderName(forEventID: "a.b-c é"), "a.b-c__")
    }

    func testMakeAndUnused() throws {
        let files = MeetingFiles.make(root: root, eventID: "e1")
        XCTAssertEqual(files.directory, root.appendingPathComponent("Meetings/e1", isDirectory: true))
        XCTAssertEqual(files.me, files.directory.appendingPathComponent("me.m4a"))
        XCTAssertEqual(files.them, files.directory.appendingPathComponent("them.m4a"))
        for expected in ["e1", "e1-2", "e1-3"] {
            let next = MeetingFiles.unused(root: root, eventID: "e1")
            XCTAssertEqual(next.directory.lastPathComponent, expected)
            try FileManager.default.createDirectory(at: next.directory, withIntermediateDirectories: true)
        }
    }

    func testDeleteAudioLeavesOtherFiles() throws {
        let files = MeetingFiles.make(root: root, eventID: "e1")
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        let other = files.directory.appendingPathComponent("meeting.json")
        for url in [files.me, files.them, other] { try Data("x".utf8).write(to: url) }
        files.deleteAudio()
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.me.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.them.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }
}
