import Foundation

/// Lifecycle of a download.
public enum DownloadPhase: String, Codable, Sendable {
    case queued
    case downloading
    case processing
    case paused
    case completed
    case failed
    case cancelled

    public var isActive: Bool {
        self == .queued || self == .downloading || self == .processing
    }
}

/// Snapshot of a download's progress.
public struct DownloadProgress: Hashable, Sendable {
    public var completedBytes: Int64
    public var totalBytes: Int64?
    public var fractionCompleted: Double?
    public var bytesPerSecond: Double?

    public init(completedBytes: Int64 = 0, totalBytes: Int64? = nil, fractionCompleted: Double? = nil, bytesPerSecond: Double? = nil) {
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.fractionCompleted = fractionCompleted
        self.bytesPerSecond = bytesPerSecond
    }

    /// Seconds remaining, when both speed and size are known.
    public var estimatedTimeRemaining: TimeInterval? {
        guard let bytesPerSecond, bytesPerSecond > 0, let totalBytes, totalBytes > completedBytes else { return nil }
        return Double(totalBytes - completedBytes) / bytesPerSecond
    }
}

/// Everything needed to (re)start a download, persisted so it survives app restarts.
public struct DownloadJob: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var title: String
    public var pageURL: URL
    public var thumbnailURL: URL?
    public var media: SelectedMedia
    public var subtitles: [SubtitleTrack]
    public var postProcessing: PostProcessingOption
    public var audioFormat: AudioFormatPreference
    public var destinationDirectory: URL
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        pageURL: URL,
        thumbnailURL: URL?,
        media: SelectedMedia,
        subtitles: [SubtitleTrack] = [],
        postProcessing: PostProcessingOption,
        audioFormat: AudioFormatPreference,
        destinationDirectory: URL,
        createdAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.pageURL = pageURL
        self.thumbnailURL = thumbnailURL
        self.media = media
        self.subtitles = subtitles
        self.postProcessing = postProcessing
        self.audioFormat = audioFormat
        self.destinationDirectory = destinationDirectory
        self.createdAt = createdAt
    }

    /// Folder holding partial data; the `.scoopypart` extension marks it as resumable.
    public var workDirectory: URL {
        let name = "\(FileNaming.sanitized(title)) \(id.uuidString.prefix(8))"
        return destinationDirectory.appending(path: name).appendingPathExtension("scoopypart")
    }
}

/// Events published by the download queue.
public enum DownloadEvent: Sendable {
    case phase(UUID, DownloadPhase)
    case progress(UUID, DownloadProgress)
    case completed(UUID, URL)
    case failed(UUID, String)
}

/// A finished track waiting for post-processing.
struct DownloadedTrack: Sendable {
    let url: URL
    let format: MediaFormat
    /// `true` when built by concatenating fragments (fragmented MP4 / TS).
    let isSegmented: Bool
}
