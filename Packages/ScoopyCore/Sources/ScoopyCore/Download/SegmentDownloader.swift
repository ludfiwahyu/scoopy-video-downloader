import Foundation

/// Downloads a segmented track (HLS or DASH) and joins it into one file.
///
/// Every finished segment is written atomically, so a resumed download skips
/// segments that are already on disk.
struct SegmentDownloader: Sendable {
    let http: any HTTPClient
    var maxConnections = 4

    func download(
        _ track: SegmentedTrack,
        headers: [String: String],
        workDirectory: URL,
        trackName: String,
        reporter: ProgressReporter
    ) async throws -> DownloadedTrack {
        let directory = workDirectory.appending(path: "\(trackName)-segments")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var pieces: [(segment: MediaSegment, file: URL)] = []
        if let initialization = track.initialization {
            pieces.append((initialization, directory.appending(path: "init")))
        }
        for (index, segment) in track.segments.enumerated() {
            pieces.append((segment, directory.appending(path: String(format: "seg-%06d", index))))
        }

        await reporter.setTotal(trackName, units: Double(pieces.count), bytes: nil)
        var remaining: [Int] = []
        for (index, piece) in pieces.enumerated() {
            let existing = FileAppender.size(of: piece.file)
            if existing > 0 {
                await reporter.restore(trackName, units: 1, bytes: existing)
            } else {
                remaining.append(index)
            }
        }

        let keys = KeyCache(http: http)
        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = remaining.makeIterator()
            func addNext() {
                guard let index = iterator.next() else { return }
                let piece = pieces[index]
                group.addTask {
                    try await withRetry {
                        try await downloadSegment(piece.segment, to: piece.file, headers: headers, keys: keys, trackName: trackName, reporter: reporter)
                    }
                }
            }
            for _ in 0..<maxConnections { addNext() }
            while try await group.next() != nil {
                addNext()
            }
        }

        let output = workDirectory.appending(path: "\(trackName).\(track.container.fileExtension)")
        try FileAppender.concatenate(pieces.map(\.file), into: output)
        try? FileManager.default.removeItem(at: directory)
        return DownloadedTrack(url: output, format: track.container, isSegmented: true)
    }

    private func downloadSegment(
        _ segment: MediaSegment,
        to file: URL,
        headers: [String: String],
        keys: KeyCache,
        trackName: String,
        reporter: ProgressReporter
    ) async throws {
        try Task.checkCancellation()
        let request = URLRequest.make(url: segment.url, headers: headers, range: segment.byteRange)
        let (data, response) = try await http.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw ScoopyError.httpStatus(response.statusCode)
        }

        var payload = data
        // Some servers ignore Range for byte-range playlists; cut the piece out ourselves.
        if let range = segment.byteRange, response.statusCode == 200, data.count > range.length {
            let start = Int(range.offset)
            let end = min(data.count, start + Int(range.length))
            payload = start < end ? data.subdata(in: start..<end) : Data()
        }

        if let key = segment.key {
            let keyData = try await keys.key(for: key.url, headers: headers)
            let iv = key.iv ?? SegmentDecryptor.defaultIV(sequenceNumber: segment.sequenceNumber)
            payload = try SegmentDecryptor.decrypt(payload, key: keyData, iv: iv)
        }

        try FileAppender.writeAtomically(payload, to: file)
        await reporter.advance(trackName, units: 1, bytes: Int64(payload.count))
    }
}

/// Fetches an HLS media playlist and turns it into a segment list.
struct HLSTrackResolver: Sendable {
    let http: any HTTPClient

    func track(for playlistURL: URL, headers: [String: String]) async throws -> SegmentedTrack {
        let (text, response) = try await withRetry { try await http.getText(playlistURL, headers: headers) }
        let baseURL = response.url ?? playlistURL
        switch try HLSParser.parse(text, baseURL: baseURL) {
        case .media(let media):
            guard media.isComplete else { throw ScoopyError.liveStreamNotSupported }
            return media.track
        case .multivariant(let multivariant):
            // A multivariant playlist where a media playlist was expected: take the best stream.
            guard let best = multivariant.variants.max(by: { ($0.bandwidth ?? 0) < ($1.bandwidth ?? 0) }) else {
                throw ScoopyError.malformedManifest("no variant streams")
            }
            return try await track(for: best.url, headers: headers)
        }
    }
}
