import Foundation

/// Runs command-line tools (yt-dlp) with cancellation and line-by-line output.
struct ProcessRunner: Sendable {
    let executableURL: URL
    var environment: [String: String] = ProcessRunner.toolEnvironment

    struct Output: Sendable {
        let stdout: Data
        let stderr: String
    }

    /// Homebrew tools need their own directory on `PATH` (yt-dlp looks for deno and ffmpeg there).
    static var toolEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let current = environment["PATH"].map { $0.split(separator: ":").map(String.init) } ?? []
        environment["PATH"] = (extra + current.filter { !extra.contains($0) }).joined(separator: ":")
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        return environment
    }

    /// Runs to completion and returns all output. Throws if the tool exits with an error.
    func run(_ arguments: [String]) async throws -> Output {
        let collector = OutputCollector()
        let status = try await run(arguments, onStdoutLine: nil, collector: collector)
        let output = collector.snapshot()
        guard status == 0 else {
            throw ProcessFailure(message: Self.lastErrorLine(in: output.stderr) ?? "exit \(status)")
        }
        return output
    }

    /// Runs and reports each stdout line as it arrives (used for progress).
    func stream(_ arguments: [String], onLine: @escaping @Sendable (String) -> Void) async throws -> Output {
        let collector = OutputCollector()
        let status = try await run(arguments, onStdoutLine: onLine, collector: collector)
        let output = collector.snapshot()
        guard status == 0 else {
            throw ProcessFailure(message: Self.lastErrorLine(in: output.stderr) ?? "exit \(status)")
        }
        return output
    }

    /// A tool exited with an error; `message` is its last error line.
    struct ProcessFailure: Error {
        let message: String
    }

    // MARK: - Implementation

    private func run(
        _ arguments: [String],
        onStdoutLine: (@Sendable (String) -> Void)?,
        collector: OutputCollector
    ) async throws -> Int32 {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            collector.appendStdout(data, onLine: onStdoutLine)
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            collector.appendStderr(data)
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
                process.terminationHandler = { process in
                    stdout.fileHandleForReading.readabilityHandler = nil
                    stderr.fileHandleForReading.readabilityHandler = nil
                    // Drain anything left after the handlers stopped.
                    collector.appendStdout(stdout.fileHandleForReading.readDataToEndOfFile(), onLine: onStdoutLine)
                    collector.appendStderr(stderr.fileHandleForReading.readDataToEndOfFile())
                    collector.flushLine(onLine: onStdoutLine)
                    if process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: process.terminationStatus)
                    }
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: ScoopyError.unsupportedContent(error.localizedDescription))
                }
            }
        } onCancel: {
            process.terminate()
        }
    }

    private static func lastErrorLine(in stderr: String) -> String? {
        stderr.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("ERROR") }
            .map { $0.replacingOccurrences(of: "ERROR: ", with: "") }
            ?? stderr.split(separator: "\n").last.map(String.init)?.nonEmpty
    }
}

/// Thread-safe buffer for process output; pipe handlers run on arbitrary queues.
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()
    private var pendingLine = Data()

    func appendStdout(_ data: Data, onLine: (@Sendable (String) -> Void)?) {
        guard !data.isEmpty else { return }
        var lines: [String] = []
        lock.withLock {
            stdout.append(data)
            guard onLine != nil else { return }
            pendingLine.append(data)
            while let newline = pendingLine.firstIndex(of: UInt8(ascii: "\n")) {
                lines.append(String(decoding: pendingLine[pendingLine.startIndex..<newline], as: UTF8.self))
                pendingLine.removeSubrange(pendingLine.startIndex...newline)
            }
        }
        lines.forEach { onLine?($0) }
    }

    func flushLine(onLine: (@Sendable (String) -> Void)?) {
        let line: String? = lock.withLock {
            guard !pendingLine.isEmpty else { return nil }
            defer { pendingLine.removeAll() }
            return String(decoding: pendingLine, as: UTF8.self)
        }
        if let line { onLine?(line) }
    }

    func appendStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { stderr.append(data) }
    }

    func snapshot() -> ProcessRunner.Output {
        lock.withLock { ProcessRunner.Output(stdout: stdout, stderr: String(decoding: stderr, as: UTF8.self)) }
    }
}
