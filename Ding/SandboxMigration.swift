import Foundation

/// Brings what an earlier sandboxed download build kept in its container into the unsandboxed app, once: the settings
/// (voice-memory choices included) and the remembered voices. Only the download build runs it.
@MainActor
struct SandboxMigration {
    static let doneKey = "sandboxContainerCopied"

    private let home: URL
    private let bundleID: String
    private let defaults: UserDefaults

    init(home: URL, bundleID: String, defaults: UserDefaults) {
        self.home = home
        self.bundleID = bundleID
        self.defaults = defaults
    }

    private var container: URL {
        home.appendingPathComponent("Library/Containers/\(bundleID)/Data/Library", isDirectory: true)
    }

    func run() {
        guard !defaults.bool(forKey: Self.doneKey) else { return }
        copySettings()
        copyVoices()
        defaults.set(true, forKey: Self.doneKey)
    }

    /// A key already stored here is kept.
    private func copySettings() {
        let plist = container.appendingPathComponent("Preferences/\(bundleID).plist")
        guard let data = try? Data(contentsOf: plist),
              let old = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    /// An existing file in the new place is kept.
    private func copyVoices() {
        let old = container.appendingPathComponent("Application Support/Voices/voices.json")
        let folder = FileVoiceStore.downloadFolder(home: home, bundleID: bundleID)
        let new = folder.appendingPathComponent("voices.json")
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.copyItem(at: old, to: new)
    }
}
