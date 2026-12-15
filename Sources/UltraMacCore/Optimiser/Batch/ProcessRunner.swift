import Foundation

/// Internal. Runs a tool and waits, killing it after `timeout`.
enum ProcessRunner {
    struct Output: Sendable {
        let status: Int32
        let stdout: Data
        let stderr: String
    }

    /// Cancelling a batch should also interrupt a running archive tool.
    static func runCancellable(_ executable: URL, _ arguments: [String], in directory: URL? = nil,
                               stdin: Data? = nil) async throws -> Output {
        let process = Process()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let output = try run(executable, arguments, in: directory, stdin: stdin, process: process)
            try Task.checkCancellation()
            return output
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Stderr goes to a temp file (read after exit). Stdout is a pipe read to its end before
    /// waiting, which avoids the 64 KB pipe deadlock. Stdin, when given, is written and closed.
    static func run(_ executable: URL, _ arguments: [String], in directory: URL? = nil,
                    stdin: Data? = nil, timeout: Duration = .seconds(300),
                    process: Process = Process()) throws -> Output {
        try Task.checkCancellation()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        let stdinPipe: Pipe? = stdin == nil ? nil : Pipe()
        if let stdinPipe { process.standardInput = stdinPipe }

        let stderrURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultramac-stderr-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: stderrURL.path, contents: nil),
              let stderrHandle = try? FileHandle(forWritingTo: stderrURL) else {
            throw EngineError("\(executable.lastPathComponent) could not prepare its log")
        }
        defer { try? FileManager.default.removeItem(at: stderrURL) }
        process.standardError = stderrHandle

        let watchdog = Watchdog(process)
        defer { try? stderrHandle.close() }
        try process.run()
        if Task.isCancelled, process.isRunning { process.terminate() }

        DispatchQueue.global().asyncAfter(deadline: .now() + seconds(of: timeout)) { [weak watchdog] in watchdog?.fire() }

        if let stdin, let stdinPipe {
            try? stdinPipe.fileHandleForWriting.write(contentsOf: stdin)
            try? stdinPipe.fileHandleForWriting.close()
        }
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.finish()

        if watchdog.didTimeOut {
            throw EngineError("\(executable.lastPathComponent) timed out")
        }
        let stderrData = (try? Data(contentsOf: stderrURL)) ?? Data()
        return Output(status: process.terminationStatus,
                      stdout: stdoutData,
                      stderr: String(decoding: stderrData, as: UTF8.self))
    }

    private static func seconds(of duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

/// Terminates a process that is still running when its time is up.
private final class Watchdog: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var finished = false
    private var timedOut = false

    init(_ process: Process) { self.process = process }

    func fire() {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, process.isRunning else { return }
        timedOut = true
        process.terminate()
    }

    func finish() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }
}
