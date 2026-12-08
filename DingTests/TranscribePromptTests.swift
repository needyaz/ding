import XCTest
import DingCore
@testable import Ding

/// The transcribe question, as a window that does not block the app.
@MainActor
final class TranscribePromptTests: XCTestCase {
    private var presented: [NSWindow] = []
    private var originalPresent: (@MainActor (NSWindow) -> Void)!

    private let event = DingEvent.test("standup", startingIn: 0)

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            originalPresent = TranscribePrompt.present
            TranscribePrompt.present = { [unowned self] window in self.presented.append(window) }
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            TranscribePrompt.present = originalPresent
        }
        super.tearDown()
    }

    private func descendants<T: NSView>(of view: NSView, as type: T.Type) -> [T] {
        view.subviews.flatMap { sub -> [T] in
            let found = (sub as? T).map { [$0] } ?? []
            return found + descendants(of: sub, as: type)
        }
    }

    private func button(titled title: String, in window: NSWindow) -> NSButton? {
        descendants(of: window.contentView!, as: NSButton.self).first { $0.title == title }
    }

    func testAskReturnsAtOnceWithTheQuestionAndButtons() throws {
        var answers: [Bool] = []
        TranscribePrompt.ask(event) { answers.append($0) }

        XCTAssertNil(NSApp.modalWindow)
        XCTAssertEqual(answers, [])
        XCTAssertEqual(presented.count, 1)
        let window = try XCTUnwrap(presented.first)
        let texts = descendants(of: window.contentView!, as: NSTextField.self).map(\.stringValue)
        XCTAssertTrue(texts.contains("Transcribe “Event standup”?"))
        XCTAssertNotNil(button(titled: "Transcribe", in: window))
        XCTAssertNotNil(button(titled: "Don't Transcribe", in: window))
    }

    func testTranscribeAnswersYesOnceAndCloses() throws {
        var answers: [Bool] = []
        TranscribePrompt.ask(event) { answers.append($0) }
        let window = try XCTUnwrap(presented.first)
        let transcribe = try XCTUnwrap(button(titled: "Transcribe", in: window))

        transcribe.performClick(nil)
        transcribe.performClick(nil)

        XCTAssertEqual(answers, [true])
        XCTAssertFalse(window.isVisible)
    }

    func testDontTranscribeAnswersNoOnce() throws {
        var answers: [Bool] = []
        TranscribePrompt.ask(event) { answers.append($0) }
        let window = try XCTUnwrap(presented.first)
        let dont = try XCTUnwrap(button(titled: "Don't Transcribe", in: window))

        dont.performClick(nil)
        dont.performClick(nil)

        XCTAssertEqual(answers, [false])
        XCTAssertFalse(window.isVisible)
    }

    func testTimersKeepFiringWhileTheQuestionIsUnanswered() {
        var answers: [Bool] = []
        TranscribePrompt.ask(event) { answers.append($0) }

        var fired = false
        let timer = Timer(timeInterval: 0.1, repeats: false) { _ in fired = true }
        RunLoop.main.add(timer, forMode: .default)
        let deadline = Date().addingTimeInterval(2)
        while !fired && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }

        XCTAssertTrue(fired)
        XCTAssertEqual(answers, [])
    }
}
