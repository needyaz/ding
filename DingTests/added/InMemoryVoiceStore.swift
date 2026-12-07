import Foundation
import DingCore
@testable import Ding

/// Keeps the remembered voices in memory.
@MainActor
final class InMemoryVoiceStore: VoiceStoring {
    var library = VoiceLibrary()
    private(set) var saves = 0
    private(set) var erased = false
    var saveError: Error?

    nonisolated init() {}

    func load() -> VoiceLibrary { library }

    func save(_ library: VoiceLibrary) throws {
        if let saveError { throw saveError }
        self.library = library
        saves += 1
    }

    func erase() throws {
        library = VoiceLibrary()
        erased = true
    }
}
