import Foundation

/// A parsed HLS playlist (RFC 8216): either a multivariant (master) or a media playlist.
public enum HLSPlaylist: Sendable {
    case multivariant(HLSMultivariantPlaylist)
    case media(HLSMediaPlaylist)
}

/// One `#EXT-X-STREAM-INF` entry.
public struct HLSVariantStream: Hashable, Sendable {
    public let url: URL
    public let bandwidth: Int?
    public let averageBandwidth: Int?
    public let width: Int?
    public let height: Int?
    public let codecs: [String]
    public let frameRate: Double?
    public let audioGroupID: String?
    public let subtitlesGroupID: String?
}

/// One `#EXT-X-MEDIA` entry.
public struct HLSRendition: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case audio = "AUDIO"
        case video = "VIDEO"
        case subtitles = "SUBTITLES"
        case closedCaptions = "CLOSED-CAPTIONS"
    }

    public let kind: Kind
    public let groupID: String
    public let name: String
    public let language: String?
    public let isDefault: Bool
    public let url: URL?
    public let characteristics: [String]
    public let channels: String?
}

public struct HLSMultivariantPlaylist: Sendable {
    public let variants: [HLSVariantStream]
    public let renditions: [HLSRendition]
}

public struct HLSMediaPlaylist: Sendable {
    public let targetDuration: Double?
    public let mediaSequence: Int
    public let initialization: MediaSegment?
    public let segments: [MediaSegment]
    /// `false` when `#EXT-X-ENDLIST` is missing, meaning the stream is live.
    public let isComplete: Bool

    public var totalDuration: Double {
        segments.reduce(0) { $0 + ($1.duration ?? 0) }
    }

    /// Container produced by concatenating the segments.
    public var container: MediaFormat {
        if initialization != nil { return .mp4 }
        let ext = segments.first?.url.pathExtension.lowercased() ?? ""
        switch ext {
        case "m4s", "mp4", "fmp4", "cmfv", "cmfa": return .mp4
        case "aac": return .aac
        case "vtt", "webvtt": return .vtt
        default: return .ts
        }
    }

    public var track: SegmentedTrack {
        SegmentedTrack(initialization: initialization, segments: segments, container: container)
    }
}
