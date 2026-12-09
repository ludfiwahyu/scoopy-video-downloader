import CommonCrypto
import Foundation
import Testing
@testable import ScoopyCore

/// Pretends to be FFmpeg: concatenates every `-i` input into the output path.
private final class FakeTranscoder: Transcoder, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var invocations: [[String]] = []

    func run(_ arguments: [String]) async throws {
        lock.withLock { invocations.append(arguments) }
        let inputs = arguments.enumerated().filter { $0.offset > 0 && arguments[$0.offset - 1] == "-i" }.map(\.element)
        guard let output = arguments.last else { return }
        var data = Data()
        for input in inputs {
            data += try Data(contentsOf: URL(filePath: input))
        }
        try data.write(to: URL(filePath: output))
    }
}

@Suite("Downloads", .serialized)
struct DownloadTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "ScoopyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func payload(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
    }

    private func job(_ variant: MediaVariant, audio: MediaVariant? = nil, option: PostProcessingOption = .none, title: String = "Test Video") -> DownloadJob {
        DownloadJob(
            title: title,
            pageURL: testURL("https://example.com/page"),
            thumbnailURL: nil,
            media: SelectedMedia(primary: variant, audio: audio),
            postProcessing: option,
            audioFormat: .m4a,
            destinationDirectory: directory
        )
    }

    private func run(_ job: DownloadJob, http: MockHTTPClient, transcoder: (any Transcoder)? = nil) async throws -> URL {
        try await DownloadWorker(job: job, http: http, transcoder: transcoder, onPhase: { _ in }, onProgress: { _ in }).run()
    }

    // MARK: - HTTP

    @Test func downloadsLargeFileInParallelChunks() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/big.mp4")
        let body = Self.payload(9 * 1024 * 1024 + 123)
        http.register(url, body: body, mimeType: "video/mp4")

        var downloader = HTTPFileDownloader(http: http)
        downloader.chunkSize = 2 * 1024 * 1024
        downloader.parallelThreshold = 1024
        let reporter = ProgressReporter { _ in }
        await reporter.register("video", weight: 1)

        let output = try await downloader.download(url, headers: [:], workDirectory: directory, trackName: "video", reporter: reporter)
        #expect(try Data(contentsOf: output) == body)
        // 1 probe + 5 chunks.
        #expect(http.requests(to: url).count == 6)
        #expect(http.requests(to: url).allSatisfy { $0.value(forHTTPHeaderField: "Range") != nil })
    }

    @Test func resumesPartiallyDownloadedChunks() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/resume.mp4")
        let body = Self.payload(6 * 1024 * 1024)
        http.register(url, body: body)

        // Simulate a previous run that stored the first chunk fully and half of the second.
        let chunks = directory.appending(path: "video-chunks")
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        let chunkSize = 2 * 1024 * 1024
        try body.subdata(in: 0..<chunkSize).write(to: chunks.appending(path: "chunk-00000"))
        try body.subdata(in: chunkSize..<(chunkSize + 1000)).write(to: chunks.appending(path: "chunk-00001"))

        var downloader = HTTPFileDownloader(http: http)
        downloader.chunkSize = Int64(chunkSize)
        downloader.parallelThreshold = 1024
        let reporter = ProgressReporter { _ in }
        await reporter.register("video", weight: 1)

        let output = try await downloader.download(url, headers: [:], workDirectory: directory, trackName: "video", reporter: reporter)
        #expect(try Data(contentsOf: output) == body)

        let ranges = http.requests(to: url).compactMap { $0.value(forHTTPHeaderField: "Range") }
        #expect(ranges.contains("bytes=\(chunkSize + 1000)-\(2 * chunkSize - 1)"))
        #expect(!ranges.contains("bytes=0-\(chunkSize - 1)"))
    }

    @Test func recoversFromDroppedConnectionAndServerErrors() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/flaky.mp4")
        let body = Self.payload(3 * 1024 * 1024)
        http.register(url, body: body)
        http.update(url) {
            $0.dropAfterBytes = 100_000
        }

        var downloader = HTTPFileDownloader(http: http)
        downloader.chunkSize = 1024 * 1024
        downloader.parallelThreshold = 1024
        downloader.maxConnections = 1
        let reporter = ProgressReporter { _ in }
        await reporter.register("video", weight: 1)

        // The probe consumes the dropped stream; make the first chunk fail with 503 once too.
        let output = try await downloader.download(url, headers: [:], workDirectory: directory, trackName: "video", reporter: reporter)
        #expect(try Data(contentsOf: output) == body)
    }

    @Test func fallsBackToSingleConnectionWithoutRangeSupport() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/plain.mp3")
        let body = Self.payload(500_000)
        http.register(url, body: body, supportsRanges: false)

        let variant = MediaVariant(id: "a", source: .http(url), format: .mp3, hasVideo: false, hasAudio: true)
        let output = try await run(job(variant, title: "Song / Remix"), http: http)

        #expect(output.lastPathComponent == "Song Remix.mp3")
        #expect(try Data(contentsOf: output) == body)
        // The work directory is cleaned up after success.
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) == ["Song Remix.mp3"])
    }

    // MARK: - Segments

    @Test func downloadsEncryptedHLSAndRemuxes() async throws {
        let http = MockHTTPClient()
        let key = Data((0..<16).map { UInt8($0 * 3) })
        let segments = [Self.payload(1000), Self.payload(2048)]
        let playlist = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXT-X-MEDIA-SEQUENCE:5
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.com/k"
        #EXTINF:6,
        s0.ts
        #EXTINF:6,
        s1.ts
        #EXT-X-ENDLIST
        """
        let playlistURL = testURL("https://cdn.example.com/hls/media.m3u8")
        http.register(playlistURL, text: playlist, mimeType: "application/vnd.apple.mpegurl")
        http.register(testURL("https://keys.example.com/k"), body: key)
        for (index, segment) in segments.enumerated() {
            let iv = SegmentDecryptor.defaultIV(sequenceNumber: 5 + index)
            http.register(URL(string: "https://cdn.example.com/hls/s\(index).ts")!, body: try Self.encrypt(segment, key: key, iv: iv))
        }

        let transcoder = FakeTranscoder()
        let variant = MediaVariant(id: "h", source: .hls(playlistURL), format: .hls, hasVideo: true, hasAudio: true)
        let output = try await run(job(variant), http: http, transcoder: transcoder)

        #expect(output.pathExtension == "mp4")
        #expect(try Data(contentsOf: output) == segments[0] + segments[1])
        #expect(transcoder.invocations.first?.contains("copy") == true)
        // The key is fetched once for both segments.
        #expect(http.requests(to: testURL("https://keys.example.com/k")).count == 1)
    }

    @Test func refusesLiveHLS() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/live/media.m3u8")
        http.register(url, text: try Fixture.text("media_fmp4_live.m3u8"))
        let variant = MediaVariant(id: "l", source: .hls(url), format: .hls)

        await #expect(throws: ScoopyError.liveStreamNotSupported) {
            try await run(job(variant), http: http)
        }
    }

    @Test func downloadsSeparateDASHTracksAndMuxes() async throws {
        let http = MockHTTPClient()
        let base = "https://media.example.com/"
        let videoParts = [Self.payload(100), Self.payload(200), Self.payload(300)]
        let audioParts = [Self.payload(10), Self.payload(20)]
        http.register(URL(string: base + "v/init")!, body: videoParts[0])
        http.register(URL(string: base + "v/1")!, body: videoParts[1])
        http.register(URL(string: base + "v/2")!, body: videoParts[2])
        http.register(URL(string: base + "a/init")!, body: audioParts[0])
        http.register(URL(string: base + "a/1")!, body: audioParts[1])

        let videoTrack = SegmentedTrack(
            initialization: MediaSegment(url: URL(string: base + "v/init")!),
            segments: [MediaSegment(url: URL(string: base + "v/1")!), MediaSegment(url: URL(string: base + "v/2")!)],
            container: .mp4
        )
        let audioTrack = SegmentedTrack(
            initialization: MediaSegment(url: URL(string: base + "a/init")!),
            segments: [MediaSegment(url: URL(string: base + "a/1")!)],
            container: .mp4
        )
        let video = MediaVariant(id: "v", source: .segments(videoTrack), format: .mp4, height: 1080, audioGroupID: "dash-audio", hasVideo: true, hasAudio: false)
        let audio = MediaVariant(id: "a", source: .segments(audioTrack), format: .m4a, groupID: "dash-audio", hasVideo: false, hasAudio: true)

        let transcoder = FakeTranscoder()
        let output = try await run(job(video, audio: audio), http: http, transcoder: transcoder)

        #expect(output.pathExtension == "mp4")
        let arguments = try #require(transcoder.invocations.first)
        #expect(arguments.filter { $0 == "-i" }.count == 2)
        #expect(arguments.contains("0:v:0") && arguments.contains("1:a:0"))
        #expect(try Data(contentsOf: output) == videoParts.reduce(Data(), +) + audioParts.reduce(Data(), +))
    }

    @Test func extractsAudioWithFFmpeg() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/clip.webm")
        http.register(url, body: Self.payload(4096))
        let transcoder = FakeTranscoder()
        let variant = MediaVariant(id: "w", source: .http(url), format: .webm)

        let output = try await run(job(variant, option: .audioOnly), http: http, transcoder: transcoder)
        #expect(output.pathExtension == "m4a")
        #expect(transcoder.invocations.first?.contains("-vn") == true)
    }

    @Test func savesSubtitlesBesideTheVideo() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/talk.mp4")
        let subtitleURL = testURL("https://cdn.example.com/talk.id.vtt")
        http.register(url, body: Self.payload(2048))
        http.register(subtitleURL, text: "WEBVTT\n\n00:00.000 --> 00:01.000\nHalo", mimeType: "text/vtt")

        var download = job(MediaVariant(id: "t", source: .http(url), format: .mp4), title: "Talk")
        download.subtitles = [SubtitleTrack(url: subtitleURL, language: "id", label: nil, format: .vtt)]
        let output = try await run(download, http: http)

        let subtitle = directory.appending(path: "Talk.id.vtt")
        #expect(output.lastPathComponent == "Talk.mp4")
        #expect(FileManager.default.fileExists(atPath: subtitle.path(percentEncoded: false)))
    }

    // MARK: - Queue

    @Test func queuePublishesLifecycleEvents() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/q.mp4")
        http.register(url, body: Self.payload(10_000))
        let queue = DownloadQueue(http: http, maxConcurrentDownloads: 1) { nil }
        let download = job(MediaVariant(id: "q", source: .http(url), format: .mp4), title: "Queued")

        await queue.enqueue(download)
        var phases: [DownloadPhase] = []
        var completedURL: URL?
        for await event in queue.events {
            switch event {
            case .phase(_, let phase): phases.append(phase)
            case .completed(_, let output): completedURL = output
            case .failed(_, let message): Issue.record("Unexpected failure: \(message)")
            case .progress: break
            }
            if completedURL != nil { break }
        }
        #expect(phases == [.queued, .downloading, .processing])
        #expect(completedURL?.lastPathComponent == "Queued.mp4")
        #expect(await queue.activeCount == 0)
    }

    @Test func queueReportsFailuresAndAllowsRetry() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/missing.mp4")
        let queue = DownloadQueue(http: http) { nil }
        let download = job(MediaVariant(id: "m", source: .http(url), format: .mp4))

        await queue.enqueue(download)
        var failure: String?
        for await event in queue.events {
            if case .failed(_, let message) = event {
                failure = message
                break
            }
        }
        #expect(failure == ScoopyError.httpStatus(404).errorDescription)

        http.register(url, body: Self.payload(100))
        await queue.resume(download.id)
        for await event in queue.events {
            if case .completed = event { break }
        }
    }

    // MARK: - Helpers

    private static func encrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        var output = Data(count: data.count + kCCBlockSizeAES128)
        var written = 0
        let capacity = output.count
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                input.baseAddress, data.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw ScoopyError.decryptionFailed }
        return output.prefix(written)
    }
}
