import AppKit
import DingCore

/// The question Ding asks when a meeting begins and automatic transcribing is set to "Ask each time".
/// It is an ordinary window, so the menu bar and the next meeting's alert keep working while it is open.
@MainActor
enum TranscribePrompt {
    /// Shows the window. The default activates the app and brings the window to the front; tests replace it.
    static var present: @MainActor (NSWindow) -> Void = { window in
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// The window that is waiting for an answer, kept alive until it is answered or closed.
    fileprivate static var open: Prompt?

    static func ask(_ event: DingEvent, answer: @escaping @MainActor (Bool) -> Void) {
        let prompt = Prompt(title: event.title, answer: answer)
        open = prompt
        present(prompt.window)
    }
}

/// The window with the question and its two buttons; each answer is passed on once.
@MainActor
fileprivate final class Prompt: NSObject, NSWindowDelegate {
    let window: NSWindow
    private var answer: (@MainActor (Bool) -> Void)?

    init(title: String, answer: @escaping @MainActor (Bool) -> Void) {
        self.answer = answer
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 130),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Ding"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let content = window.contentView!
        let question = NSTextField(wrappingLabelWithString: "Transcribe “\(title)”?")
        question.font = .boldSystemFont(ofSize: 13)
        question.frame = NSRect(x: 20, y: 80, width: 380, height: 40)
        let detail = NSTextField(wrappingLabelWithString: "Ding writes down what is said and keeps the transcript on your Mac.")
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.frame = NSRect(x: 20, y: 52, width: 380, height: 20)

        let dontTranscribe = NSButton(title: "Don't Transcribe", target: self, action: #selector(dontTranscribe(_:)))
        dontTranscribe.bezelStyle = .rounded
        dontTranscribe.keyEquivalent = "\u{1b}"
        dontTranscribe.frame = NSRect(x: 160, y: 16, width: 140, height: 28)
        let transcribe = NSButton(title: "Transcribe", target: self, action: #selector(transcribe(_:)))
        transcribe.bezelStyle = .rounded
        transcribe.keyEquivalent = "\r"
        transcribe.frame = NSRect(x: 260, y: 16, width: 140, height: 28)

        for view in [question, detail, dontTranscribe, transcribe] {
            content.addSubview(view)
        }
    }

    @objc private func transcribe(_ sender: NSButton) {
        finish(true)
    }

    @objc private func dontTranscribe(_ sender: NSButton) {
        finish(false)
    }

    /// Closing the window with its close box answers no.
    func windowWillClose(_ notification: Notification) {
        _ = takeAnswer(false)
    }

    private func finish(_ yes: Bool) {
        if takeAnswer(yes) {
            window.close()
        }
    }

    /// Passes the answer on the first time only; returns false when it was already answered.
    private func takeAnswer(_ yes: Bool) -> Bool {
        guard let answer else { return false }
        self.answer = nil
        answer(yes)
        // Released on the next turn of the main queue, so the window and its buttons are not freed mid-click.
        DispatchQueue.main.async { TranscribePrompt.open = nil }
        return true
    }
}
