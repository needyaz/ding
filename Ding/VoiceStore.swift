import Foundation
import DingCore

/// Where the remembered voices are kept: numbers only, on this Mac.
@MainActor
protocol VoiceStoring: AnyObject {
    func load() -> VoiceLibrary
    func save(_ library: VoiceLibrary) throws
    /// Removes the stored file, leaving nothing behind.
    func erase() throws
}

/// One JSON file, root/Voices/voices.json, in the app's own container (not the app group folder the recorder uses).
@MainActor
final class FileVoiceStore: VoiceStoring {
    private let folder: URL
    /// The voices file of an earlier sandboxed build, which erasing removes too.
    private let legacyFile: URL?
    private var file: URL { folder.appendingPathComponent("voices.json") }

    init(root: URL = FileVoiceStore.defaultRoot()) {
        folder = root.appendingPathComponent("Voices", isDirectory: true)
        legacyFile = nil
    }

    private init(folder: URL, legacyFile: URL) {
        self.folder = folder
        self.legacyFile = legacyFile
    }

    /// The download build's Voices folder: in the app's own Application Support folder, never the shared one.
    static func downloadFolder(home: URL, bundleID: String) -> URL {
        home.appendingPathComponent("Library/Application Support/\(bundleID)/Voices", isDirectory: true)
    }

    /// The store of the unsandboxed download build; erasing also clears the old sandbox container's copy.
    static func download(home: URL, bundleID: String) -> FileVoiceStore {
        FileVoiceStore(
            folder: downloadFolder(home: home, bundleID: bundleID),
            legacyFile: home.appendingPathComponent(
                "Library/Containers/\(bundleID)/Data/Library/Application Support/Voices/voices.json"))
    }

    nonisolated static func defaultRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// A missing or unreadable file gives an empty library.
    func load() -> VoiceLibrary {
        guard let data = try? Data(contentsOf: file),
              let library = try? JSONDecoder().decode(VoiceLibrary.self, from: data) else { return VoiceLibrary() }
        return library
    }

    func save(_ library: VoiceLibrary) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(library)
        do {
            try data.write(to: file, options: [.atomic, .completeFileProtection])
        } catch {
            // Where file protection is unavailable, keep the plain atomic write.
            try data.write(to: file, options: .atomic)
        }
    }

    func erase() throws {
        if let legacyFile, FileManager.default.fileExists(atPath: legacyFile.path) { try FileManager.default.removeItem(at: legacyFile) }
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        if left.isEmpty { try? FileManager.default.removeItem(at: folder) }
    }
}
