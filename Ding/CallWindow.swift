import Foundation
import DingCore

/// Looks at the Zoom or Teams call window for who is in the call and who is highlighted as speaking.
@MainActor
protocol CallWindowReading: AnyObject {
    /// Whether Ding may use the Accessibility interface; nothing is read without it.
    var isTrusted: Bool { get }
    /// Asks for the permission: the system prompt, then System Settings' Accessibility list.
    func requestAccess()
    /// nil when no call window is found. On the main actor; the timed loop uses `scan` instead.
    func read(service: MeetingService) -> CallWindowSnapshot?
    /// Returns at once, on the main actor; the closure it returns does the slow reading and runs off the main thread.
    func scan(service: MeetingService) -> @Sendable () -> CallWindowSnapshot?
}

extension CallWindowReading {
    func scan(service: MeetingService) -> @Sendable () -> CallWindowSnapshot? {
        let snapshot = read(service: service)
        return { snapshot }
    }
}

#if DING_DIRECT
import AppKit
import ApplicationServices

/// Reads the call window of the Zoom or Teams desktop app through the Accessibility interface. The window layouts
/// are the apps' own, so this looks for what they label: participant rows, and the entry marked as speaking.
@MainActor
final class AccessibilityCallWindow: CallWindowReading {
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    private nonisolated static let nodeLimit = 3000

    var isTrusted: Bool { AXIsProcessTrusted() }

    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(Self.settingsURL)
    }

    func scan(service: MeetingService) -> @Sendable () -> CallWindowSnapshot? {
        { Self.walk(service: service) }
    }

    func read(service: MeetingService) -> CallWindowSnapshot? { Self.walk(service: service) }

    private nonisolated static func walk(service: MeetingService) -> CallWindowSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let ids: [String]
        switch service {
        case .zoom: ids = ["us.zoom.xos"]
        case .teams: ids = ["com.microsoft.teams2", "com.microsoft.teams"]
        default: return nil
        }
        guard let app = ids.lazy.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }).first
        else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let windows = Self.value(root, kAXWindowsAttribute) as? [AXUIElement], !windows.isEmpty else { return nil }
        var participants: [String] = []
        var speaking: String?
        var own: String?
        var visited = 0
        func walk(_ element: AXUIElement, depth: Int) {
            visited += 1
            guard depth < 14, visited < Self.nodeLimit else { return }
            let role = Self.value(element, kAXRoleAttribute) as? String
            if role == kAXRowRole || role == kAXCellRole {
                let label = Self.label(element) ?? Self.firstText(element)
                if let label, let entry = Self.entry(from: label) {
                    if !participants.contains(entry.name) { participants.append(entry.name) }
                    if entry.isSpeaking { speaking = entry.name }
                    if entry.isMe { own = entry.name }
                }
            }
            for child in Self.value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth: depth + 1) }
        }
        for window in windows { walk(window, depth: 0) }
        return CallWindowSnapshot(participants: participants, speaking: speaking, ownName: own)
    }

    /// "Ana (Me), Computer audio muted, speaking" gives Ana, the user's own entry, speaking.
    nonisolated static func entry(from label: String) -> (name: String, isSpeaking: Bool, isMe: Bool)? {
        let parts = label.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard var name = parts.first, !name.isEmpty, name.count < 80 else { return nil }
        let isMe = name.range(of: "(me)", options: .caseInsensitive) != nil
        if isMe { name = name.replacingOccurrences(of: "(me)", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces) }
        let isSpeaking = parts.dropFirst().contains { $0.lowercased() == "speaking" || $0.lowercased() == "active speaker" }
        return name.isEmpty ? nil : (name, isSpeaking, isMe)
    }

    private nonisolated static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &out) == .success ? out : nil
    }

    private nonisolated static func label(_ element: AXUIElement) -> String? {
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute] {
            if let text = value(element, attribute) as? String, !text.isEmpty { return text }
        }
        return nil
    }

    private nonisolated static func firstText(_ element: AXUIElement) -> String? {
        for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let text = (value(child, kAXValueAttribute) as? String) ?? label(child), !text.isEmpty { return text }
        }
        return nil
    }
}
#endif
