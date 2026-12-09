import Foundation
import Observation
import ScoopyCore

/// What a row in the downloads list is doing right now.
enum ItemStatus: Equatable {
    case analyzing
    case choosingQuality
    case queued
    case downloading
    case processing
    case paused
    case completed
    case failed(String)
    case cancelled

    init(_ phase: DownloadPhase) {
        switch phase {
        case .queued: self = .queued
        case .downloading: self = .downloading
        case .processing: self = .processing
        case .paused: self = .paused
        case .completed: self = .completed
        case .failed: self = .failed(String(localized: "Download failed."))
        case .cancelled: self = .cancelled
        }
    }

    var isActive: Bool {
        switch self {
        case .analyzing, .choosingQuality, .queued, .downloading, .processing: true
        default: false
        }
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    var phase: DownloadPhase {
        switch self {
        case .analyzing, .choosingQuality, .queued: .queued
        case .downloading: .downloading
        case .processing: .processing
        case .paused: .paused
        case .completed: .completed
        case .failed: .failed
        case .cancelled: .cancelled
        }
    }
}

/// One download, observed individually so only its row redraws on progress.
@MainActor
@Observable
final class DownloadItem: Identifiable {
    let id: UUID
    let link: IncomingLink
    let createdAt: Date

    var title: String
    var siteName: String
    var thumbnailURL: URL?
    var qualitySummary: String?
    var isAudio = false
    var status: ItemStatus
    var progress = DownloadProgress()
    var fileURL: URL?
    /// Set once a quality is chosen; needed to resume or retry.
    var job: DownloadJob?
    /// The person asked to download this again even though it was downloaded before.
    var allowsRepeat = false

    /// The original video's page. Finished items restored from history keep it as their link,
    /// because their job is discarded once the file exists.
    var originalURL: URL {
        job?.pageURL ?? link.url
    }

    init(id: UUID = UUID(), link: IncomingLink, status: ItemStatus = .analyzing, createdAt: Date = .now) {
        self.id = id
        self.link = link
        self.status = status
        self.createdAt = createdAt
        title = link.url.host() ?? link.url.absoluteString
        siteName = link.url.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
    }

    /// Rebuilds an item from persisted history.
    convenience init(record: DownloadRecord) {
        let job = record.job
        let pageURL = URL(string: record.pageURLString) ?? URL(filePath: "/")
        self.init(id: record.id, link: IncomingLink(url: pageURL), status: ItemStatus(record.phase), createdAt: record.createdAt)
        title = record.title
        siteName = record.siteName
        thumbnailURL = record.thumbnailURLString.flatMap(URL.init(string:))
        qualitySummary = record.qualitySummary
        fileURL = record.fileURL
        self.job = job
        isAudio = job?.media.primary.isAudioOnly ?? false || job?.postProcessing == .audioOnly
        if let message = record.errorMessage, record.phase == .failed {
            status = .failed(message)
        }
        if let total = record.totalBytes {
            progress = DownloadProgress(completedBytes: record.phase == .completed ? total : 0, totalBytes: total)
        }
    }

    func apply(_ job: DownloadJob, result: ExtractionResult) {
        self.job = job
        title = job.title
        siteName = result.siteName
        thumbnailURL = job.thumbnailURL
        qualitySummary = job.media.summary
        isAudio = job.media.primary.isAudioOnly || job.postProcessing == .audioOnly
        progress = DownloadProgress(totalBytes: job.media.estimatedSize)
    }
}
