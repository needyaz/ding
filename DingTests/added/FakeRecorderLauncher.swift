import Foundation
@testable import Ding

/// Stands in for the recorder program: nothing is started, and each test plays the helper's side by hand.
final class FakeRecorderLauncher: RecorderLaunching {
    private final class Process: RecorderProcess {
        let owner: FakeRecorderLauncher
        init(owner: FakeRecorderLauncher) { self.owner = owner }
        func send(_ command: String) { owner.sent.append(command) }
        func terminate() { owner.terminated = true }
    }

    private struct Callbacks {
        let output: @MainActor (Data) -> Void
        let error: @MainActor (String) -> Void
        let exit: @MainActor (Int32) -> Void
    }

    private(set) var launches: [[String]] = []
    private(set) var sent: [String] = []
    private(set) var terminated = false
    var launchError: Error?
    private var callbacks: [Callbacks] = []

    func launch(arguments: [String],
                onOutput: @escaping @MainActor (Data) -> Void,
                onError: @escaping @MainActor (String) -> Void,
                onExit: @escaping @MainActor (Int32) -> Void) throws -> RecorderProcess {
        if let launchError { throw launchError }
        launches.append(arguments)
        callbacks.append(Callbacks(output: onOutput, error: onError, exit: onExit))
        return Process(owner: self)
    }

    @MainActor func emit(_ data: Data) { callbacks.last?.output(data) }
    @MainActor func emitLine(_ json: String) { emit(Data((json + "\n").utf8)) }
    @MainActor func emitError(_ line: String) { callbacks.last?.error(line) }
    @MainActor func exit(_ status: Int32) { callbacks.last?.exit(status) }
    @MainActor func exit(_ status: Int32, launch index: Int) { callbacks[index].exit(status) }
}
