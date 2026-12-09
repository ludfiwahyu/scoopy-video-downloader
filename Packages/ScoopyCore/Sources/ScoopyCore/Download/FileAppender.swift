import Foundation

/// Helpers for writing download data to disk.
enum FileAppender {
    /// Size of a file, or 0 if it doesn't exist.
    static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Opens `url` for appending, creating it when missing.
    static func handleForAppending(to url: URL) throws -> FileHandle {
        let path = url.path(percentEncoded: false)
        if !FileManager.default.fileExists(atPath: path) {
            guard FileManager.default.createFile(atPath: path, contents: nil) else {
                throw ScoopyError.fileSystem(url.lastPathComponent)
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        return handle
    }

    /// Writes `parts` one after another into `output`, streaming 1 MB at a time.
    static func concatenate(_ parts: [URL], into output: URL) throws {
        try? FileManager.default.removeItem(at: output)
        let writer = try handleForAppending(to: output)
        defer { try? writer.close() }
        for part in parts {
            let reader = try FileHandle(forReadingFrom: part)
            defer { try? reader.close() }
            while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
                try writer.write(contentsOf: chunk)
            }
        }
    }

    /// Writes data atomically by renaming a temporary file into place, so a
    /// half-written file is never mistaken for a finished one on resume.
    static func writeAtomically(_ data: Data, to url: URL) throws {
        let temporary = url.appendingPathExtension("tmp")
        try data.write(to: temporary)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temporary, to: url)
    }
}
