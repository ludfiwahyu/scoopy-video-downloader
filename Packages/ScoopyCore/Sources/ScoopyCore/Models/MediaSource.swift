import Foundation

/// A byte range inside a resource, as used by HTTP `Range` requests.
public struct ByteRange: Hashable, Codable, Sendable {
    public let offset: Int64
    public let length: Int64

    public init(offset: Int64, length: Int64) {
        self.offset = offset
        self.length = length
    }

    /// Value for an HTTP `Range` header, e.g. `bytes=100-199`.
    public var httpHeaderValue: String {
        "bytes=\(offset)-\(offset + length - 1)"
    }
}

/// AES-128 key information for an encrypted HLS segment.
public struct SegmentKey: Hashable, Codable, Sendable {
    public let url: URL
    /// 16-byte initialization vector. `nil` means "derive from media sequence number".
    public let iv: Data?

    public init(url: URL, iv: Data?) {
        self.url = url
        self.iv = iv
    }
}

/// One downloadable piece of a segmented stream.
public struct MediaSegment: Hashable, Codable, Sendable {
    public let url: URL
    public let byteRange: ByteRange?
    public let key: SegmentKey?
    /// Sequence number, used to derive the AES IV when the playlist doesn't specify one.
    public let sequenceNumber: Int
    public let duration: Double?

    public init(
        url: URL,
        byteRange: ByteRange? = nil,
        key: SegmentKey? = nil,
        sequenceNumber: Int = 0,
        duration: Double? = nil
    ) {
        self.url = url
        self.byteRange = byteRange
        self.key = key
        self.sequenceNumber = sequenceNumber
        self.duration = duration
    }
}

/// A fully resolved list of segments (e.g. from a DASH manifest or an HLS media playlist).
public struct SegmentedTrack: Hashable, Codable, Sendable {
    public let initialization: MediaSegment?
    public let segments: [MediaSegment]
    /// Container produced when the segments are concatenated (`.mp4`, `.webm`, `.ts`).
    public let container: MediaFormat

    public init(initialization: MediaSegment?, segments: [MediaSegment], container: MediaFormat) {
        self.initialization = initialization
        self.segments = segments
        self.container = container
    }
}

/// Where the bytes of a variant come from.
public indirect enum MediaSource: Hashable, Codable, Sendable {
    /// A single progressive file.
    case http(URL)
    /// An HLS media playlist; segments are resolved right before downloading.
    case hls(URL)
    /// Pre-resolved segments (DASH).
    case segments(SegmentedTrack)
    /// Video and audio delivered separately and muxed after download.
    case separate(video: MediaSource, audio: MediaSource)
    /// Fetched by an external engine (yt-dlp) that knows the site.
    case external(ExternalMedia)
}
