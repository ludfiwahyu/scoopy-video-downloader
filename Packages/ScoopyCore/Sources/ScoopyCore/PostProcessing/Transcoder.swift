import Foundation

/// Runs media conversion commands. Abstracted so tests don't need FFmpeg.
public protocol Transcoder: Sendable {
    func run(_ arguments: [String]) async throws
}

/// Runs a local `ffmpeg` binary.
public struct FFmpegTranscoder: Transcoder {
    public let executableURL: URL

    public init(executableURL: URL) {
        self.executableURL = executableURL
    }

    /// Finds FFmpeg: a custom path, a copy bundled in the app, or a Homebrew install.
    public static func locate(customPath: String? = nil) -> FFmpegTranscoder? {
        var candidates: [URL] = []
        if let customPath = customPath?.nonEmpty {
            candidates.append(URL(filePath: customPath))
        }
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "ffmpeg") {
            candidates.append(bundled)
        }
        candidates += ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].map { URL(filePath: $0) }
        return candidates
            .first { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
            .map(FFmpegTranscoder.init(executableURL:))
    }

    public func run(_ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"] + arguments
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice

        Log.postProcessing.debug("ffmpeg \(arguments.joined(separator: " "), privacy: .public)")

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { process in
                    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else if process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        let message = String(decoding: errorData, as: UTF8.self)
                            .split(separator: "\n").suffix(2).joined(separator: " ")
                        continuation.resume(throwing: ScoopyError.postProcessingFailed(message.nonEmpty ?? "exit \(process.terminationStatus)"))
                    }
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: ScoopyError.postProcessingFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            process.terminate()
        }
    }
}
