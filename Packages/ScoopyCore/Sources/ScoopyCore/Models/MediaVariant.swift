import Foundation

/// One rendition of a media item that can be downloaded.
public struct MediaVariant: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var source: MediaSource
    public var format: MediaFormat
    public var width: Int?
    public var height: Int?
    /// Bits per second.
    public var bitrate: Int?
    public var frameRate: Double?
    public var videoCodec: String?
    public var audioCodec: String?
    public var language: String?
    public var label: String?
    public var estimatedSize: Int64?
    public var isLive: Bool
    /// Set on video-only variants that must be combined with an audio variant of this group.
    public var audioGroupID: String?
    /// Set on audio variants that belong to a group referenced by `audioGroupID`.
    public var groupID: String?
    public var isDefault: Bool
    /// Whether the variant carries a picture.
    public var hasVideo: Bool
    /// Whether the variant carries sound on its own (without a separate audio track).
    public var hasAudio: Bool
    /// Extra request headers, e.g. `Referer` and `Cookie`.
    public var headers: [String: String]

    public init(
        id: String,
        source: MediaSource,
        format: MediaFormat,
        width: Int? = nil,
        height: Int? = nil,
        bitrate: Int? = nil,
        frameRate: Double? = nil,
        videoCodec: String? = nil,
        audioCodec: String? = nil,
        language: String? = nil,
        label: String? = nil,
        estimatedSize: Int64? = nil,
        isLive: Bool = false,
        audioGroupID: String? = nil,
        groupID: String? = nil,
        isDefault: Bool = false,
        hasVideo: Bool? = nil,
        hasAudio: Bool? = nil,
        headers: [String: String] = [:]
    ) {
        self.id = id
        self.source = source
        self.format = format
        self.width = width
        self.height = height
        self.bitrate = bitrate
        self.frameRate = frameRate
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.language = language
        self.label = label
        self.estimatedSize = estimatedSize
        self.isLive = isLive
        self.audioGroupID = audioGroupID
        self.groupID = groupID
        self.isDefault = isDefault
        self.hasVideo = hasVideo ?? (format.kind == .video)
        self.hasAudio = hasAudio ?? (audioGroupID == nil && format.kind != .subtitle)
        self.headers = headers
    }

    // MARK: - Derived

    public var isAudioOnly: Bool { !hasVideo && hasAudio }

    /// Short resolution label such as "1080p" or "4K".
    public var resolutionLabel: String? {
        guard let height else { return nil }
        // Portrait videos are labelled by their shorter edge, like landscape ones.
        let lines = min(height, width ?? height)
        switch lines {
        case 2000...: return "4K"
        case 1400..<2000: return "1440p"
        default: return "\(lines)p"
        }
    }

    /// Human-readable summary like "1080p · MP4 · 4.2 Mbps".
    public var summary: String {
        var parts: [String] = []
        if let resolutionLabel {
            parts.append(resolutionLabel)
        } else if isAudioOnly {
            parts.append(String(localized: "Audio"))
        }
        parts.append(format == .hls ? "HLS" : format == .dash ? "DASH" : format.rawValue.uppercased())
        if let language, isAudioOnly {
            parts.append(language)
        }
        if let bitrate {
            parts.append(Self.formatBitrate(bitrate))
        }
        return parts.joined(separator: " · ")
    }

    static func formatBitrate(_ bitsPerSecond: Int) -> String {
        if bitsPerSecond >= 1_000_000 {
            return String(format: "%.1f Mbps", Double(bitsPerSecond) / 1_000_000)
        }
        return "\(bitsPerSecond / 1000) kbps"
    }
}

/// A subtitle file offered alongside a media item.
public struct SubtitleTrack: Identifiable, Hashable, Codable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let language: String?
    public let label: String?
    public let format: MediaFormat

    public init(url: URL, language: String?, label: String?, format: MediaFormat) {
        self.url = url
        self.language = language
        self.label = label
        self.format = format
    }
}
