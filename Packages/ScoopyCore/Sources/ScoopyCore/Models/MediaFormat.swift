import Foundation

/// What a piece of media contains, independent of its container.
public enum MediaKind: String, Codable, Sendable {
    case video
    case audio
    case subtitle
    case unknown
}

/// Container or delivery format of a media resource.
public enum MediaFormat: String, Codable, Sendable, CaseIterable {
    case mp4
    case m4a
    case mov
    case mkv
    case webm
    case mp3
    case aac
    case ogg
    case flac
    case wav
    case ts
    case hls
    case dash
    case vtt
    case srt
    case unknown

    // MARK: - Classification

    public var kind: MediaKind {
        switch self {
        case .mp4, .mov, .mkv, .webm, .ts, .hls, .dash: .video
        case .m4a, .mp3, .aac, .ogg, .flac, .wav: .audio
        case .vtt, .srt: .subtitle
        case .unknown: .unknown
        }
    }

    /// Whether the result can end up in an MP4 container without re-encoding.
    public var isMP4Compatible: Bool {
        switch self {
        case .mp4, .m4a, .mov, .hls, .ts, .aac: true
        default: false
        }
    }

    /// Tie-breaker score used when two renditions share a resolution.
    /// Order: MP4 > MKV > HLS > DASH > WebM > everything else.
    public var preferenceScore: Int {
        switch self {
        case .mp4: 100
        case .m4a: 95
        case .mov: 90
        case .mkv: 80
        case .hls: 70
        case .dash: 60
        case .webm: 50
        case .mp3: 45
        case .aac: 44
        case .ts: 40
        case .flac, .wav: 35
        case .ogg: 30
        case .vtt, .srt, .unknown: 10
        }
    }

    /// File extension used for the downloaded file.
    public var fileExtension: String {
        switch self {
        case .hls: "ts"
        case .dash: "mp4"
        case .unknown: "bin"
        default: rawValue
        }
    }

    // MARK: - Detection

    /// Detects a format from a MIME type such as `video/mp4` or `application/vnd.apple.mpegurl`.
    public init?(mimeType: String) {
        let mime = mimeType
            .split(separator: ";").first.map(String.init)?
            .trimmingCharacters(in: .whitespaces)
            .lowercased() ?? ""
        switch mime {
        case "video/mp4", "video/x-m4v": self = .mp4
        case "audio/mp4", "audio/x-m4a", "audio/m4a": self = .m4a
        case "video/quicktime": self = .mov
        case "video/x-matroska", "video/mkv": self = .mkv
        case "video/webm", "audio/webm": self = .webm
        case "audio/mpeg", "audio/mp3": self = .mp3
        case "audio/aac", "audio/x-aac": self = .aac
        case "audio/ogg", "video/ogg", "application/ogg": self = .ogg
        case "audio/flac", "audio/x-flac": self = .flac
        case "audio/wav", "audio/x-wav", "audio/wave": self = .wav
        case "video/mp2t": self = .ts
        case "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl":
            self = .hls
        case "application/dash+xml": self = .dash
        case "text/vtt": self = .vtt
        case "application/x-subrip", "text/srt": self = .srt
        default: return nil
        }
    }

    /// Detects a format from a URL path extension.
    public init?(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "mp4", "m4v": self = .mp4
        case "m4a": self = .m4a
        case "mov": self = .mov
        case "mkv": self = .mkv
        case "webm": self = .webm
        case "mp3": self = .mp3
        case "aac": self = .aac
        case "ogg", "oga", "ogv", "opus": self = .ogg
        case "flac": self = .flac
        case "wav": self = .wav
        case "ts": self = .ts
        case "m3u8", "m3u": self = .hls
        case "mpd": self = .dash
        case "vtt": self = .vtt
        case "srt": self = .srt
        default: return nil
        }
    }

    /// Detects a format from a URL, ignoring query and fragment.
    public init?(url: URL) {
        self.init(pathExtension: url.pathExtension)
    }
}
