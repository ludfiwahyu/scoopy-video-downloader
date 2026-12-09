#if DEBUG
import Foundation
import ScoopyCore

/// Sample data for SwiftUI previews.
@MainActor
enum PreviewData {
    static func clipboard(for model: DownloadsModel, suggestion: Bool = false) -> ClipboardWatcher {
        let watcher = ClipboardWatcher(pipeline: ExtractionPipeline(http: URLSessionHTTPClient()), downloads: model)
        if suggestion {
            let result = choice.result
            let media = SelectedMedia(primary: choice.options[1], audio: nil)
            watcher.showPreviewSuggestion(ClipboardSuggestion(link: IncomingLink(url: result.pageURL), result: result, media: media))
        }
        return watcher
    }

    static func model(empty: Bool = false) -> DownloadsModel {
        let model = DownloadsModel(services: .live())
        if !empty {
            model.loadPreviewItems(items)
        }
        return model
    }

    static var items: [DownloadItem] {
        [
            item("Sunset over Bali & Lombok — 4K Drone Film", site: "vimeo.com", quality: "4K · HLS · 18.2 Mbps",
                 status: .downloading, completed: 612_000_000, total: 1_480_000_000, speed: 14_200_000),
            item("Lecture 3: Concurrency in Swift", site: "school.example.com", quality: "1080p · MP4 · 4.8 Mbps",
                 status: .processing, completed: 380_000_000, total: 380_000_000),
            item("Podcast Episode 112", site: "podcasts.example.org", quality: "Audio · M4A · 128 kbps",
                 status: .paused, completed: 21_000_000, total: 64_000_000, isAudio: true),
            item("Morning News Recap", site: "news.example.com", quality: nil, status: .analyzing),
            item("Big Buck Bunny", site: "test-streams.mux.dev", quality: "1080p · HLS · 6.2 Mbps",
                 status: .completed, completed: 452_000_000, total: 452_000_000),
            item("Members-only Workshop", site: "academy.example.net", quality: "720p · DASH",
                 status: .failed("This media is protected by DRM and can’t be downloaded."))
        ]
    }

    private static func item(
        _ title: String,
        site: String,
        quality: String?,
        status: ItemStatus,
        completed: Int64 = 0,
        total: Int64? = nil,
        speed: Double? = nil,
        isAudio: Bool = false
    ) -> DownloadItem {
        let item = DownloadItem(link: IncomingLink(url: URL(string: "https://\(site)/watch")!), status: status)
        item.title = title
        item.siteName = site
        item.qualitySummary = quality
        item.isAudio = isAudio
        let fraction = total.map { Double(completed) / Double($0) }
        item.progress = DownloadProgress(completedBytes: completed, totalBytes: total, fractionCompleted: fraction, bytesPerSecond: speed)
        return item
    }

    static var choice: PendingChoice {
        let page = URL(string: "https://vimeo.com/123")!
        let variants = [
            MediaVariant(id: "4k", source: .hls(page), format: .hls, width: 3840, height: 2160, bitrate: 18_200_000, frameRate: 30, videoCodec: "hvc1.2.4.L153", estimatedSize: 1_480_000_000),
            MediaVariant(id: "1080", source: .hls(page), format: .hls, width: 1920, height: 1080, bitrate: 6_200_000, frameRate: 30, videoCodec: "avc1.640028", estimatedSize: 505_000_000),
            MediaVariant(id: "720", source: .http(page), format: .mp4, width: 1280, height: 720, bitrate: 2_500_000, frameRate: 30, videoCodec: "avc1.64001f", estimatedSize: 204_000_000),
            MediaVariant(id: "aac", source: .http(page), format: .m4a, bitrate: 128_000, audioCodec: "mp4a.40.2", language: "en", label: "English", estimatedSize: 10_400_000, hasVideo: false, hasAudio: true)
        ]
        let result = ExtractionResult(title: "Sunset over Bali & Lombok — 4K Drone Film", pageURL: page, variants: variants, extractorID: "preview")
        return PendingChoice(id: UUID(), result: result, options: variants, postProcessing: .none)
    }
}
#endif
