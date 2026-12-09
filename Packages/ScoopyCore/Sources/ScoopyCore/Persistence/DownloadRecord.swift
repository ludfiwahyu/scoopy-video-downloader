import Foundation
import SwiftData

/// Persistent history entry for a download. Unfinished records carry their job so they can resume.
@Model
public final class DownloadRecord {
    @Attribute(.unique) public var id: UUID
    public var title: String
    public var pageURLString: String
    public var siteName: String
    public var thumbnailURLString: String?
    public var qualitySummary: String
    public var phaseRawValue: String
    public var errorMessage: String?
    public var filePath: String?
    public var totalBytes: Int64?
    public var createdAt: Date
    public var completedAt: Date?
    /// Encoded `DownloadJob`; cleared once the download finishes.
    public var jobData: Data?

    public init(job: DownloadJob, siteName: String) {
        id = job.id
        title = job.title
        pageURLString = job.pageURL.absoluteString
        self.siteName = siteName
        thumbnailURLString = job.thumbnailURL?.absoluteString
        qualitySummary = job.media.summary
        phaseRawValue = DownloadPhase.queued.rawValue
        totalBytes = job.media.estimatedSize
        createdAt = job.createdAt
        jobData = try? JSONEncoder().encode(job)
    }

    // MARK: - Typed accessors

    public var phase: DownloadPhase {
        get { DownloadPhase(rawValue: phaseRawValue) ?? .failed }
        set { phaseRawValue = newValue.rawValue }
    }

    public var job: DownloadJob? {
        jobData.flatMap { try? JSONDecoder().decode(DownloadJob.self, from: $0) }
    }

    public var fileURL: URL? {
        filePath.map { URL(filePath: $0) }
    }
}
