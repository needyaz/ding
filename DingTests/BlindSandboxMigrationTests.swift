import XCTest
import DingCore
@testable import Ding

@MainActor
final class BlindSandboxMigrationTests: XCTestCase {
    private let bundleID = "blue.luci.Ding.migtest"
    private var home: URL!
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        home = FileManager.default.temporaryDirectory.appendingPathComponent("BlindMig-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        suiteName = "blue.luci.DingTests.mig.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: home)
        super.tearDown()
    }

    private var container: URL { home.appendingPathComponent("Library/Containers/\(bundleID)/Data/Library", isDirectory: true) }
    private var oldVoices: URL { container.appendingPathComponent("Application Support/Voices/voices.json") }
    private var newVoices: URL { home.appendingPathComponent("Library/Application Support/\(bundleID)/Voices/voices.json") }
    private var strayVoices: URL { home.appendingPathComponent("Library/Application Support/Voices/voices.json") }

    private func library() -> VoiceLibrary {
        var lib = VoiceLibrary()
        lib.rememberNamed(name: "Sam", print: VoicePrint(values: [1, 0]), lineCount: 2, meetingID: "a",
                          meetingEnd: Date(timeIntervalSince1970: 0), sample: "hi")
        return lib
    }

    private func seedOldContainer() throws {
        try FileVoiceStore(root: container.appendingPathComponent("Application Support")).save(library())
        let prefs = container.appendingPathComponent("Preferences", isDirectory: true)
        try FileManager.default.createDirectory(at: prefs, withIntermediateDirectories: true)
        let plist: [String: Any] = [Pref.rememberNamedVoices: true, Pref.rememberUnknownVoices: true]
        try (plist as NSDictionary).write(to: prefs.appendingPathComponent("\(bundleID).plist"))
    }

    private func seedStray() throws -> Data {
        try FileManager.default.createDirectory(at: strayVoices.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("{\"stray\":true}".utf8)
        try data.write(to: strayVoices)
        return data
    }

    func testFirstLaunchCopiesVoicesAndSettingsOnceAndLeavesTheStrayFileAlone() throws {
        try seedOldContainer()
        let stray = try seedStray()
        defaults.set(false, forKey: Pref.rememberUnknownVoices)
        let migration = SandboxMigration(home: home, bundleID: bundleID, defaults: defaults)
        migration.run()
        XCTAssertEqual(FileVoiceStore.download(home: home, bundleID: bundleID).load(), library(),
                       "Expected the remembered voices from the old container to be available in the new location")
        XCTAssertTrue(defaults.bool(forKey: Pref.rememberNamedVoices), "Expected the old voice-memory choice to be copied")
        XCTAssertFalse(defaults.bool(forKey: Pref.rememberUnknownVoices), "Expected a setting already stored to be kept")
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.doneKey), "Expected the copy to be marked done")
        XCTAssertEqual(try Data(contentsOf: strayVoices), stray, "Expected the shared Voices file to stay unchanged")

        try FileManager.default.removeItem(at: newVoices)
        defaults.removeObject(forKey: Pref.rememberNamedVoices)
        migration.run()
        XCTAssertEqual(FileVoiceStore.download(home: home, bundleID: bundleID).load(), VoiceLibrary(),
                       "Expected the voices not to be copied a second time")
        XCTAssertNil(defaults.object(forKey: Pref.rememberNamedVoices), "Expected settings not to be copied a second time")
    }

    func testAMissingContainerIsNotAnErrorAndAnExistingNewFileIsKept() throws {
        SandboxMigration(home: home, bundleID: bundleID, defaults: defaults).run()
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.doneKey), "Expected a first launch without a container to finish normally")

        try seedOldContainer()
        var mine = VoiceLibrary()
        mine.rememberNamed(name: "Kim", print: VoicePrint(values: [0, 1]), lineCount: 1, meetingID: "b",
                           meetingEnd: Date(timeIntervalSince1970: 0), sample: nil)
        try FileVoiceStore.download(home: home, bundleID: bundleID).save(mine)
        let again = UserDefaults(suiteName: suiteName + ".b")!
        defer { again.removePersistentDomain(forName: suiteName + ".b") }
        SandboxMigration(home: home, bundleID: bundleID, defaults: again).run()
        XCTAssertEqual(FileVoiceStore.download(home: home, bundleID: bundleID).load(), mine,
                       "Expected voices already in the new location to be kept")
        XCTAssertTrue(again.bool(forKey: Pref.rememberNamedVoices), "Expected the old settings to be copied")
    }

    func testForgetAllRemovesBothCopiesAndNothingReturnsAtTheNextLaunch() throws {
        try seedOldContainer()
        let stray = try seedStray()
        SandboxMigration(home: home, bundleID: bundleID, defaults: defaults).run()
        let store = FileVoiceStore.download(home: home, bundleID: bundleID)
        XCTAssertFalse(store.load().voices.isEmpty, "Expected remembered voices after the first launch")
        let service = VoiceMemoryService(store: store, access: FakeMeetingVoiceAccess(), preferences: Preferences())
        service.forgetAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: newVoices.path), "Expected the new voices file to be gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldVoices.path), "Expected the old container voices file to be gone")
        SandboxMigration(home: home, bundleID: bundleID, defaults: defaults).run()
        XCTAssertTrue(FileVoiceStore.download(home: home, bundleID: bundleID).load().voices.isEmpty,
                      "Expected no voices to return at the next launch")
        XCTAssertEqual(try Data(contentsOf: strayVoices), stray, "Expected the shared Voices file to stay unchanged")
    }
}
