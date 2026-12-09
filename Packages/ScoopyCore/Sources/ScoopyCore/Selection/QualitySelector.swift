import Foundation

/// The variant(s) chosen for download.
public struct SelectedMedia: Hashable, Codable, Sendable {
    public let primary: MediaVariant
    /// Separate audio, when `primary` is video-only.
    public let audio: MediaVariant?

    public init(primary: MediaVariant, audio: MediaVariant?) {
        self.primary = primary
        self.audio = audio
    }

    /// Source to download, combining video and audio when needed.
    public var source: MediaSource {
        guard let audio else { return primary.source }
        // yt-dlp fetches and merges both in one go: "video+audio".
        if case .external(let video) = primary.source, case .external(let sound) = audio.source {
            return .external(ExternalMedia(pageURL: video.pageURL, formatSelector: "\(video.formatSelector)+\(sound.formatSelector)"))
        }
        return .separate(video: primary.source, audio: audio.source)
    }

    public var headers: [String: String] {
        primary.headers.merging(audio?.headers ?? [:]) { current, _ in current }
    }

    public var summary: String {
        primary.summary
    }

    public var estimatedSize: Int64? {
        guard let videoSize = primary.estimatedSize else { return nil }
        return videoSize + (audio?.estimatedSize ?? 0)
    }
}

public enum SelectionOutcome: Hashable, Sendable {
    case selected(SelectedMedia)
    /// The user asked to pick manually; offer these options, best first.
    case needsUserChoice([MediaVariant])
    case none
}

/// Ranks and picks renditions according to the user's preferences.
public struct QualitySelector: Sendable {
    public var preferences: SelectionPreferences

    public init(preferences: SelectionPreferences) {
        self.preferences = preferences
    }

    // MARK: - Selection

    public func select(from result: ExtractionResult, forceUserChoice: Bool = false) -> SelectionOutcome {
        let candidates = result.variants.filter { !$0.isLive }
        guard !candidates.isEmpty else { return .none }

        let ranked = rank(candidates)
        if forceUserChoice || preferences.quality == .ask {
            return ranked.isEmpty ? .none : .needsUserChoice(ranked)
        }

        if preferences.postProcessing == .audioOnly {
            return selectAudioOnly(from: candidates).map(SelectionOutcome.selected) ?? .none
        }

        // When every rendition exceeds the limit, fall back to the smallest video.
        let filtered = applyLimits(to: ranked)
        guard let primary = filtered.first ?? ranked.last(where: \.hasVideo) ?? ranked.first else { return .none }
        return .selected(completing(primary, in: candidates))
    }

    /// Pairs a video-only variant with the best matching audio.
    public func completing(_ variant: MediaVariant, in variants: [MediaVariant]) -> SelectedMedia {
        guard let group = variant.audioGroupID else {
            return SelectedMedia(primary: variant, audio: nil)
        }
        let audio = bestAudio(from: variants.filter { $0.groupID == group }, matching: variant)
        return SelectedMedia(primary: variant, audio: audio)
    }

    // MARK: - Ranking

    /// Playable variants (video first), best first.
    public func rank(_ variants: [MediaVariant]) -> [MediaVariant] {
        let video = variants.filter(\.hasVideo).sorted(by: isBetterVideo)
        let audio = variants.filter(\.isAudioOnly).sorted(by: isBetterAudio)
        return video + audio
    }

    private func isBetterVideo(_ lhs: MediaVariant, _ rhs: MediaVariant) -> Bool {
        let lhsLines = lines(of: lhs)
        let rhsLines = lines(of: rhs)
        if lhsLines != rhsLines {
            return lhsLines > rhsLines
        }
        if preferences.preferMP4, lhs.format.preferenceScore != rhs.format.preferenceScore {
            return lhs.format.preferenceScore > rhs.format.preferenceScore
        }
        if (lhs.bitrate ?? 0) != (rhs.bitrate ?? 0) {
            return (lhs.bitrate ?? 0) > (rhs.bitrate ?? 0)
        }
        return lhs.format.preferenceScore > rhs.format.preferenceScore
    }

    private func isBetterAudio(_ lhs: MediaVariant, _ rhs: MediaVariant) -> Bool {
        let lhsRank = languageRank(of: lhs)
        let rhsRank = languageRank(of: rhs)
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
        if (lhs.bitrate ?? 0) != (rhs.bitrate ?? 0) { return (lhs.bitrate ?? 0) > (rhs.bitrate ?? 0) }
        return lhs.format.preferenceScore > rhs.format.preferenceScore
    }

    /// Lower is better; variants without a preferred language rank after all preferred ones.
    private func languageRank(of variant: MediaVariant) -> Int {
        guard let language = variant.language?.lowercased() else { return preferences.preferredAudioLanguages.count }
        for (index, preferred) in preferences.preferredAudioLanguages.enumerated() {
            let preferred = preferred.lowercased()
            if language == preferred || language.hasPrefix(preferred + "-") || preferred.hasPrefix(language + "-") {
                return index
            }
        }
        return preferences.preferredAudioLanguages.count
    }

    /// Resolution by the shorter edge, so portrait and landscape compare fairly.
    /// Unknown resolutions rank below known ones.
    private func lines(of variant: MediaVariant) -> Int {
        guard let height = variant.height else { return 0 }
        return min(height, variant.width ?? height)
    }

    // MARK: - Filters

    private func applyLimits(to ranked: [MediaVariant]) -> [MediaVariant] {
        var result = ranked.filter(\.hasVideo)
        if result.isEmpty { result = ranked }

        if preferences.forceMP4 {
            let compatible = result.filter { $0.format.isMP4Compatible && !isNonMP4Codec($0.videoCodec) }
            if !compatible.isEmpty { result = compatible }
        }

        if let maximum = preferences.quality.maximumLines {
            result = result.filter { lines(of: $0) <= maximum }
        } else if preferences.quality == .custom {
            result = result.filter { variant in
                guard let height = variant.height else { return true }
                let width = variant.width ?? 0
                // Compare orientation-independently.
                let (longEdge, shortEdge) = (max(width, height), min(width, height))
                let limitLong = max(preferences.customMaxWidth, preferences.customMaxHeight)
                let limitShort = min(preferences.customMaxWidth, preferences.customMaxHeight)
                return longEdge <= limitLong && shortEdge <= limitShort
            }
        }
        return result
    }

    private func isNonMP4Codec(_ codec: String?) -> Bool {
        guard let codec = codec?.lowercased() else { return false }
        return codec.hasPrefix("vp8") || codec.hasPrefix("vp9") || codec.hasPrefix("vp09")
    }

    private func bestAudio(from audio: [MediaVariant], matching video: MediaVariant) -> MediaVariant? {
        // Keep container families together so muxing can stream-copy.
        let sameFamily = audio.filter { ($0.format == .webm) == (video.format == .webm) }
        return (sameFamily.isEmpty ? audio : sameFamily).sorted(by: isBetterAudio).first
    }

    private func selectAudioOnly(from variants: [MediaVariant]) -> SelectedMedia? {
        if let audio = variants.filter(\.isAudioOnly).sorted(by: isBetterAudio).first {
            return SelectedMedia(primary: audio, audio: nil)
        }
        // No audio-only rendition: download the smallest video that has sound and extract it.
        let withSound = variants.filter { $0.hasVideo && ($0.hasAudio || $0.audioGroupID != nil) }
        guard let smallest = withSound.sorted(by: { lines(of: $0) < lines(of: $1) }).first else { return nil }
        return completing(smallest, in: variants)
    }
}
