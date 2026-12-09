import Foundation
import ScoopyCore

/// Long-lived core services shared by every window.
struct AppServices: Sendable {
    let http: any HTTPClient
    let pipeline: ExtractionPipeline
    let queue: DownloadQueue

    static func live() -> AppServices {
        let http = URLSessionHTTPClient()
        return AppServices(
            http: http,
            pipeline: ExtractionPipeline(
                http: http,
                externalBackend: { AppSettings.locateYtDlp() },
                pageRenderer: HeadlessPageRenderer()
            ),
            queue: DownloadQueue(
                http: http,
                maxConcurrentDownloads: AppSettings.maxConcurrentDownloads,
                delayBetweenDownloads: AppSettings.delayBetweenDownloads,
                transcoderProvider: { AppSettings.locateFFmpeg() },
                externalBackendProvider: { AppSettings.locateYtDlp() }
            )
        )
    }
}
