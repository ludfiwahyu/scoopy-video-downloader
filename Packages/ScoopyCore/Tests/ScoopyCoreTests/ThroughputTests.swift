import Foundation
import Testing
@testable import ScoopyCore

/// Guards against CPU overhead in the download path (actor hops, file writes, concatenation).
/// Data comes from memory, so the number reflects Scoopy's own cost, not the network.
@Suite("Throughput")
struct ThroughputTests {
    @Test func chunkedDownloadSustainsHighThroughput() async throws {
        let size = 256 * 1024 * 1024
        let http = MockHTTPClient()
        let url = testURL("https://cdn.example.com/large.mp4")
        http.register(url, body: Data(count: size))

        let directory = FileManager.default.temporaryDirectory.appending(path: "ScoopyThroughput-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let reporter = ProgressReporter { _ in }
        await reporter.register("video", weight: 1)

        let clock = ContinuousClock()
        let elapsed = try await clock.measure {
            _ = try await HTTPFileDownloader(http: http)
                .download(url, headers: [:], workDirectory: directory, trackName: "video", reporter: reporter)
        }
        let seconds = elapsed / .seconds(1)
        let megabytesPerSecond = Double(size) / 1_048_576 / seconds
        print("Chunked download throughput: \(Int(megabytesPerSecond)) MB/s (\(String(format: "%.2f", seconds)) s for 256 MB)")

        // Far above any real connection; failing means the engine itself became a bottleneck.
        #expect(megabytesPerSecond > 150)
    }
}
