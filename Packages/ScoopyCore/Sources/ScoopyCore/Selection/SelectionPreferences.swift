import Foundation

/// How Scoopy picks a quality when a link offers several.
public enum QualityPreference: String, Codable, CaseIterable, Sendable {
    case best
    case max2160p
    case max1080p
    case max720p
    case max480p
    case max360p
    case custom
    case ask

    /// Maximum shorter-edge resolution, or `nil` for no limit.
    public var maximumLines: Int? {
        switch self {
        case .best, .ask, .custom: nil
        case .max2160p: 2160
        case .max1080p: 1080
        case .max720p: 720
        case .max480p: 480
        case .max360p: 360
        }
    }
}

/// Container for audio when the user only wants sound.
public enum AudioFormatPreference: String, Codable, CaseIterable, Sendable {
    case m4a
    case mp3
    case original
}

/// What happens to the file after it's downloaded.
public enum PostProcessingOption: String, Codable, CaseIterable, Sendable {
    /// Keep the downloaded container (still muxes separate audio/video).
    case none
    /// Make sure the result is an MP4 file.
    case mp4
    /// Keep only the audio.
    case audioOnly

    init?(schemeValue: String) {
        switch schemeValue.lowercased() {
        case "mp4": self = .mp4
        case "audio": self = .audioOnly
        case "none", "original": self = .none
        default: return nil
        }
    }

    var schemeValue: String {
        switch self {
        case .none: "none"
        case .mp4: "mp4"
        case .audioOnly: "audio"
        }
    }
}

public struct SelectionPreferences: Hashable, Sendable {
    public var quality: QualityPreference
    public var customMaxWidth: Int
    public var customMaxHeight: Int
    /// Among renditions of the same resolution, prefer MP4.
    public var preferMP4: Bool
    /// Only use MP4-compatible renditions when any exist, even at a lower resolution.
    public var forceMP4: Bool
    public var postProcessing: PostProcessingOption
    public var audioFormat: AudioFormatPreference
    /// BCP-47 language codes in order of preference, e.g. `["id", "en"]`.
    public var preferredAudioLanguages: [String]

    public init(
        quality: QualityPreference = .best,
        customMaxWidth: Int = 1920,
        customMaxHeight: Int = 1080,
        preferMP4: Bool = true,
        forceMP4: Bool = false,
        postProcessing: PostProcessingOption = .none,
        audioFormat: AudioFormatPreference = .m4a,
        preferredAudioLanguages: [String] = []
    ) {
        self.quality = quality
        self.customMaxWidth = customMaxWidth
        self.customMaxHeight = customMaxHeight
        self.preferMP4 = preferMP4
        self.forceMP4 = forceMP4
        self.postProcessing = postProcessing
        self.audioFormat = audioFormat
        self.preferredAudioLanguages = preferredAudioLanguages
    }
}
