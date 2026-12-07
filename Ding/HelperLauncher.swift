import Foundation

/// The only code that starts a program: the recorder helper inside the app bundle.
final class HelperLauncher: RecorderLaunching {
    static let relativePath = "Contents/Helpers/ding-recorder"

    private final class Child: RecorderProcess {
        let process = Process()
        let input = Pipe()

        func send(_ command: String) {
            try? input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
        }

        func terminate() {
            if process.isRunning { process.terminate() }
        }
    }

    private let bundleURL: URL

    init(bundleURL: URL = Bundle.main.bundleURL) {
        // A write to a helper that already died must fail with an error, not kill Ding.
        signal(SIGPIPE, SIG_IGN)
        self.bundleURL = bundleURL
    }

    func launch(arguments: [String],
                onOutput: @escaping @MainActor (Data) -> Void,
                onError: @escaping @MainActor (String) -> Void,
                onExit: @escaping @MainActor (Int32) -> Void) throws -> RecorderProcess {
        let child = Child()
        let output = Pipe()
        let errors = Pipe()
        child.process.executableURL = bundleURL.appendingPathComponent(Self.relativePath)
        child.process.arguments = arguments
        child.process.standardInput = child.input
        child.process.standardOutput = output
        child.process.standardError = errors

        let group = DispatchGroup()
        group.enter()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; group.leave(); return }
            DispatchQueue.main.async { MainActor.assumeIsolated { onOutput(data) } }
        }
        group.enter()
        var pending = Data()
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                if !pending.isEmpty, let text = String(data: pending, encoding: .utf8) {
                    DispatchQueue.main.async { MainActor.assumeIsolated { onError(text) } }
                }
                group.leave()
                return
            }
            pending.append(data)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                DispatchQueue.main.async { MainActor.assumeIsolated { onError(line) } }
            }
        }
        // Exit is reported once, after the pipes have drained so no output arrives after it.
        child.process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.global().async {
                _ = group.wait(timeout: .now() + 2)
                DispatchQueue.main.async { MainActor.assumeIsolated { onExit(status) } }
            }
        }
        try child.process.run()
        return child
    }
}
