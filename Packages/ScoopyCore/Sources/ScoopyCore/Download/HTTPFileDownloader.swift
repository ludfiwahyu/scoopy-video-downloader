import Foundation

/// Downloads a progressive file, in parallel byte-range chunks when the server allows it.
///
/// Each chunk is stored as its own file inside the work directory, so an interrupted
/// download resumes from the last byte written, even after the app restarts.
struct HTTPFileDownloader: Sendable {
    let http: any HTTPClient
    var chunkSize: Int64 = 8 * 1024 * 1024
    var maxConnections = 4
    /// Files smaller than this are fetched in one request.
    var parallelThreshold: Int64 = 4 * 1024 * 1024

    func download(
        _ url: URL,
        headers: [String: String],
        workDirectory: URL,
        trackName: String,
        reporter: ProgressReporter
    ) async throws -> URL {
        let output = workDirectory.appending(path: "\(trackName).data")
        let chunkDirectory = workDirectory.appending(path: "\(trackName)-chunks")

        let probe = try await withRetry { try await probeRanges(url, headers: headers) }
        if let total = probe.totalBytes, probe.supportsRanges, total > parallelThreshold {
            do {
                try FileManager.default.createDirectory(at: chunkDirectory, withIntermediateDirectories: true)
                try await downloadChunks(url, headers: headers, total: total, chunkDirectory: chunkDirectory, trackName: trackName, reporter: reporter)
                let parts = chunkURLs(in: chunkDirectory, count: chunkCount(for: total))
                try FileAppender.concatenate(parts, into: output)
                try? FileManager.default.removeItem(at: chunkDirectory)
                return output
            } catch RangeError.ignored {
                Log.download.info("Server ignored Range header; falling back to a single connection")
                try? FileManager.default.removeItem(at: chunkDirectory)
                await reporter.reset(trackName)
            }
        }

        try await downloadSingle(url, headers: headers, output: output, totalBytes: probe.totalBytes, trackName: trackName, reporter: reporter)
        return output
    }

    // MARK: - Probe

    private struct Probe: Sendable {
        let supportsRanges: Bool
        let totalBytes: Int64?
    }

    private enum RangeError: Error {
        case ignored
    }

    /// Requests the first byte to learn the size and whether ranges work.
    private func probeRanges(_ url: URL, headers: [String: String]) async throws -> Probe {
        let request = URLRequest.make(url: url, headers: headers, range: ByteRange(offset: 0, length: 1))
        let (response, body) = try await http.stream(for: request)
        _ = body // Dropping the stream cancels the transfer.

        switch response.statusCode {
        case 206:
            let total = (response.value(forHTTPHeaderField: "Content-Range"))
                .flatMap { $0.split(separator: "/").last }
                .flatMap { Int64($0) }
            return Probe(supportsRanges: total != nil, totalBytes: total)
        case 200..<300:
            let length = response.expectedContentLength
            return Probe(supportsRanges: false, totalBytes: length > 0 ? length : nil)
        default:
            throw ScoopyError.httpStatus(response.statusCode)
        }
    }

    // MARK: - Chunked

    private func chunkCount(for total: Int64) -> Int {
        Int((total + chunkSize - 1) / chunkSize)
    }

    private func chunkURLs(in directory: URL, count: Int) -> [URL] {
        (0..<count).map { directory.appending(path: String(format: "chunk-%05d", $0)) }
    }

    private func downloadChunks(
        _ url: URL,
        headers: [String: String],
        total: Int64,
        chunkDirectory: URL,
        trackName: String,
        reporter: ProgressReporter
    ) async throws {
        let count = chunkCount(for: total)
        let files = chunkURLs(in: chunkDirectory, count: count)
        await reporter.setTotal(trackName, units: Double(total), bytes: total)

        // Account for data already on disk from a previous attempt.
        var remaining: [Int] = []
        for index in 0..<count {
            let expected = min(chunkSize, total - Int64(index) * chunkSize)
            let existing = min(FileAppender.size(of: files[index]), expected)
            await reporter.restore(trackName, units: Double(existing), bytes: existing)
            if existing < expected {
                remaining.append(index)
            }
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = remaining.makeIterator()
            func addNext() {
                guard let index = iterator.next() else { return }
                let start = Int64(index) * chunkSize
                let expected = min(chunkSize, total - start)
                group.addTask {
                    try await withRetry {
                        try await downloadChunk(url, headers: headers, file: files[index], start: start, length: expected, trackName: trackName, reporter: reporter)
                    }
                }
            }
            for _ in 0..<maxConnections { addNext() }
            while try await group.next() != nil {
                addNext()
            }
        }
    }

    private func downloadChunk(
        _ url: URL,
        headers: [String: String],
        file: URL,
        start: Int64,
        length: Int64,
        trackName: String,
        reporter: ProgressReporter
    ) async throws {
        let existing = FileAppender.size(of: file)
        if existing > length {
            try? FileManager.default.removeItem(at: file)
        }
        let offset = existing > length ? 0 : existing
        guard offset < length else { return }

        let range = ByteRange(offset: start + offset, length: length - offset)
        let (response, body) = try await http.stream(for: URLRequest.make(url: url, headers: headers, range: range))
        if response.statusCode == 200 { throw RangeError.ignored }
        guard response.statusCode == 206 else { throw ScoopyError.httpStatus(response.statusCode) }

        let handle = try FileAppender.handleForAppending(to: file)
        defer { try? handle.close() }
        var written = offset
        for try await data in body {
            // Never write past the chunk boundary, even if the server sends more.
            let allowed = Int(min(Int64(data.count), length - written))
            guard allowed > 0 else { break }
            try handle.write(contentsOf: allowed == data.count ? data : data.prefix(allowed))
            written += Int64(allowed)
            await reporter.advance(trackName, units: Double(allowed), bytes: Int64(allowed))
        }
        guard written == length else {
            throw URLError(.networkConnectionLost)
        }
    }

    // MARK: - Single connection

    private func downloadSingle(
        _ url: URL,
        headers: [String: String],
        output: URL,
        totalBytes: Int64?,
        trackName: String,
        reporter: ProgressReporter
    ) async throws {
        await reporter.setTotal(trackName, units: Double(totalBytes ?? 0), bytes: totalBytes)
        try await withRetry {
            // Without range support the transfer can't resume, so start over.
            try? FileManager.default.removeItem(at: output)
            await reporter.reset(trackName)
            let (response, body) = try await http.stream(for: URLRequest.make(url: url, headers: headers))
            guard (200..<300).contains(response.statusCode) else {
                throw ScoopyError.httpStatus(response.statusCode)
            }
            let handle = try FileAppender.handleForAppending(to: output)
            defer { try? handle.close() }
            for try await data in body {
                try handle.write(contentsOf: data)
                await reporter.advance(trackName, units: Double(data.count), bytes: Int64(data.count))
            }
        }
        if totalBytes == nil {
            // Size was unknown until now; mark the track complete.
            let size = FileAppender.size(of: output)
            await reporter.setTotal(trackName, units: Double(size), bytes: size)
        }
    }
}
