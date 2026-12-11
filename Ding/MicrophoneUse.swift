import Foundation
import CoreAudio

/// Which processes are recording from the microphone, as raw bundle IDs; the model decides which are calls.
@MainActor
protocol MicrophoneUseSource: AnyObject {
    var bundleIDsUsingMicrophone: [String] { get }
    var onChange: (() -> Void)? { get set }
}

/// Reports no apps: for tests and for macOS before 14.2.
@MainActor
final class InertMicrophoneUse: MicrophoneUseSource {
    var bundleIDsUsingMicrophone: [String] { [] }
    var onChange: (() -> Void)?
}

/// Reads Core Audio's per-process objects (macOS 14.2 and later); needs no permission.
@MainActor
final class CoreAudioMicrophoneUse: MicrophoneUseSource {
    var onChange: (() -> Void)? {
        didSet { listenIfNeeded() }
    }
    private var listening = false
    private var watched: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var listBlock: AudioObjectPropertyListenerBlock?

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() -> [AudioObjectID] {
        guard #available(macOS 14.2, *) else { return [] }
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects
    }

    private static func isRunningInput(_ object: AudioObjectID) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        var address = address(kAudioProcessPropertyIsRunningInput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func bundleID(_ object: AudioObjectID) -> String? {
        guard #available(macOS 14.2, *) else { return nil }
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    var bundleIDsUsingMicrophone: [String] {
        Self.processObjects().filter(Self.isRunningInput).compactMap(Self.bundleID)
    }

    private func listenIfNeeded() {
        guard !listening, onChange != nil, #available(macOS 14.2, *) else { return }
        listening = true
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.watchProcesses()
                self?.onChange?()
            }
        }
        listBlock = block
        var address = Self.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        watchProcesses()
    }

    /// Each process object gets a listener on whether it records, once.
    private func watchProcesses() {
        guard #available(macOS 14.2, *) else { return }
        let current = Set(Self.processObjects())
        for (object, block) in watched where !current.contains(object) {
            var address = Self.address(kAudioProcessPropertyIsRunningInput)
            AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
            watched[object] = nil
        }
        for object in current where watched[object] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.onChange?() }
            }
            var address = Self.address(kAudioProcessPropertyIsRunningInput)
            if AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr { watched[object] = block }
        }
    }
}
