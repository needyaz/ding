import XCTest
import AppKit
import DingCore
@testable import Ding

@MainActor
final class BlindTranscribePromptWindowTests: XCTestCase {
    private var savedPresent: (@MainActor (NSWindow) -> Void)!

    override func setUp() {
        super.setUp()
        savedPresent = TranscribePrompt.present
    }

    override func tearDown() {
        TranscribePrompt.present = savedPresent
        super.tearDown()
    }

    private struct Asked {
        var windows: [NSWindow] = []
        var answers: [Bool] = []
        var modalSeenDuringAsk = false
    }

    /// Asks with `present` captured. A watchdog ends a blocking modal session so a blocking ask cannot hang the run.
    private func ask(_ box: inout Asked, event: DingEvent = .test("standup", startingIn: 60)) {
        var windows: [NSWindow] = []
        var answers: [Bool] = []
        var modal = false
        TranscribePrompt.present = { windows.append($0) }
        let watchdog = Timer(timeInterval: 0.3, repeats: false) { _ in
            MainActor.assumeIsolated {
                modal = true
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(watchdog, forMode: .common)
        TranscribePrompt.ask(event) { answers.append($0) }
        watchdog.invalidate()
        box = Asked(windows: windows, answers: answers, modalSeenDuringAsk: modal)
        liveAnswers = { answers }
    }

    private var liveAnswers: () -> [Bool] = { [] }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { subviews(of: $0) }
    }

    private func button(_ title: String, in window: NSWindow) -> NSButton? {
        guard let content = window.contentView else { return nil }
        return subviews(of: content).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    func testAskReturnsAtOnceWithWindowShowingQuestionAndButtons() {
        var box = Asked()
        let event = DingEvent.test("standup", startingIn: 60)
        ask(&box, event: event)
        XCTAssertFalse(box.modalSeenDuringAsk, "Expected ask to return at once without blocking in a modal session, but it blocked")
        XCTAssertNil(NSApp.modalWindow, "Expected no modal session after asking")
        XCTAssertTrue(liveAnswers().isEmpty, "Expected no answer yet after asking, got \(liveAnswers())")
        XCTAssertEqual(box.windows.count, 1, "Expected present to be called once with the window, got \(box.windows.count) calls")
        let captured = box.windows.first
        XCTAssertNotNil(captured?.contentView, "Expected a window with content to be handed to present")
        guard let window = captured, let content = window.contentView else { return }
        let texts = subviews(of: content).compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(texts.contains("Transcribe “\(event.title)”?"), "Expected the question text, got \(texts)")
        XCTAssertNotNil(button("Transcribe", in: window), "Expected a Transcribe button")
        XCTAssertNotNil(button("Don't Transcribe", in: window), "Expected a Don't Transcribe button")
        button("Don't Transcribe", in: window)?.performClick(nil)
    }

    func testClickingTranscribeAnswersYesOnceAndCloses() {
        var box = Asked()
        ask(&box)
        let captured = box.windows.first
        XCTAssertNotNil(captured, "Expected a window to be handed to present")
        guard let window = captured else { return }
        let found = button("Transcribe", in: window)
        XCTAssertNotNil(found, "Expected a Transcribe button in the window")
        guard let yes = found else { return }
        var closed = 0
        let token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in closed += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        yes.performClick(nil)
        yes.performClick(nil)
        XCTAssertEqual(liveAnswers(), [true], "Expected exactly one yes answer, got \(liveAnswers())")
        XCTAssertGreaterThanOrEqual(closed, 1, "Expected the window to close after the click")
        XCTAssertFalse(window.isVisible, "Expected the window not to be visible after the click")
    }

    func testClickingDontTranscribeAnswersNoOnce() {
        var box = Asked()
        ask(&box)
        let captured = box.windows.first
        XCTAssertNotNil(captured, "Expected a window to be handed to present")
        guard let window = captured else { return }
        let found = button("Don't Transcribe", in: window)
        XCTAssertNotNil(found, "Expected a Don't Transcribe button in the window")
        guard let no = found else { return }
        no.performClick(nil)
        if let yes = button("Transcribe", in: window) { yes.performClick(nil) }
        XCTAssertEqual(liveAnswers(), [false], "Expected exactly one no answer, got \(liveAnswers())")
    }

    func testTimerFiresInDefaultModeWhileQuestionIsUnanswered() {
        var box = Asked()
        ask(&box)
        var fired = false
        let timer = Timer(timeInterval: 0.05, repeats: false) { _ in fired = true }
        RunLoop.main.add(timer, forMode: .default)
        let deadline = Date().addingTimeInterval(2)
        while !fired && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        timer.invalidate()
        XCTAssertFalse(box.modalSeenDuringAsk, "Expected asking not to block in a modal session")
        XCTAssertTrue(box.windows.count == 1 && liveAnswers().isEmpty, "Expected the question to be shown and still unanswered")
        XCTAssertTrue(fired, "Expected a default-mode timer to fire while the question is unanswered, but it did not within two seconds")
        if let window = box.windows.first { button("Don't Transcribe", in: window)?.performClick(nil) }
    }
}
