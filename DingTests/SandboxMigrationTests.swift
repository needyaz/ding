import XCTest
import DingCore
@testable import Ding

/// The download build's one-time copy from the old sandbox container, on a temporary home folder.
@MainActor
final class SandboxMigrationTests: XCTestCase {
    private let bundleID = "blue.luci.DingTest"
    private var home: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        home = FileManager.default.temporaryDirectory.appendingPathComponent("DingMigration-\(UUID().uuidString)", isDirectory: true)
        suite = "SandboxMigrationTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
        super.tearDown()
    }

    private var oldLibrary: URL { home.appendingPathComponent("Library/Containers/\(bundleID)/Data/Library/Application Support/Voices/voices.json") }
    private var newLibrary: URL { home.appendingPathComponent("Library/Application Support/\(bundleID)/Voices/voices.json") }
    private var sharedLibrary: URL { home.appendingPathComponent("Library/Application Support/Voices/voices.json") }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func library() -> VoiceLibrary {
        var library = VoiceLibrary()
        library.rememberNamed(name: "Sam", print: VoicePrint(values: [1, 0]), lineCount: 2, meetingID: "a",
                              meetingEnd: Date(timeIntervalSince1970: 0), sample: "hi")
        return library
    }

    private func seedContainer() throws {
        let plist = home.appendingPathComponent("Library/Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist")
        try write(PropertyListSerialization.data(fromPropertyList: [Pref.rememberNamedVoices: true, Pref.rememberUnknownVoices: true,
                                                                    "other": "old"], format: .xml, options: 0), to: plist)
        try write(JSONEncoder().encode(library()), to: oldLibrary)
    }

    private func migration() -> SandboxMigration {
        SandboxMigration(home: home, bundleID: bundleID, defaults: defaults)
    }

    func testFirstRunCopiesSettingsAndVoicesAndKeepsWhatIsThere() throws {
        try seedContainer()
        defaults.set("new", forKey: "other")
        migration().run()
        XCTAssertTrue(defaults.bool(forKey: Pref.rememberNamedVoices))
        XCTAssertTrue(defaults.bool(forKey: Pref.rememberUnknownVoices))
        XCTAssertEqual(defaults.string(forKey: "other"), "new")
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.doneKey))
        XCTAssertEqual(FileVoiceStore.download(home: home, bundleID: bundleID).load(), library())
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldLibrary.path))
    }

    func testItCopiesOnlyOnce() throws {
        try seedContainer()
        migration().run()
        try FileManager.default.removeItem(at: newLibrary)
        defaults.removeObject(forKey: Pref.rememberNamedVoices)
        migration().run()
        XCTAssertFalse(FileManager.default.fileExists(atPath: newLibrary.path))
        XCTAssertNil(defaults.object(forKey: Pref.rememberNamedVoices))
    }

    func testAMissingContainerIsNotAnErrorAndAnExistingFileIsKept() throws {
        migration().run()
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.doneKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: newLibrary.path))

        defaults.removeObject(forKey: SandboxMigration.doneKey)
        try seedContainer()
        try write(Data("{}".utf8), to: newLibrary)
        migration().run()
        XCTAssertEqual(try Data(contentsOf: newLibrary), Data("{}".utf8))
    }

    func testForgetAllClearsBothPlacesAndLeavesTheSharedFileAlone() throws {
        try seedContainer()
        try write(Data("shared".utf8), to: sharedLibrary)
        migration().run()
        let store = FileVoiceStore.download(home: home, bundleID: bundleID)
        let service = VoiceMemoryService(store: store, access: FakeMeetingVoiceAccess(), preferences: Preferences())
        XCTAssertEqual(service.library, library())
        service.forgetAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: newLibrary.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldLibrary.path))
        XCTAssertEqual(FileVoiceStore.download(home: home, bundleID: bundleID).load(), VoiceLibrary())
        XCTAssertEqual(try Data(contentsOf: sharedLibrary), Data("shared".utf8))
        migration().run()
        XCTAssertFalse(FileManager.default.fileExists(atPath: newLibrary.path))
    }
}
