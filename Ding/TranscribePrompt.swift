import AppKit
import DingCore

/// The question Ding asks when a meeting begins and automatic transcribing is set to "Ask each time".
@MainActor
enum TranscribePrompt {
    static func ask(_ event: DingEvent, answer: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Transcribe “\(event.title)”?"
        alert.informativeText = "Ding writes down what is said and keeps the transcript on your Mac."
        alert.addButton(withTitle: "Transcribe")
        alert.addButton(withTitle: "Don't Transcribe")
        NSApp.activate(ignoringOtherApps: true)
        answer(alert.runModal() == .alertFirstButtonReturn)
    }
}
