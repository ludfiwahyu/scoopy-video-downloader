import Foundation

/// Converts parsed HLS playlists into `MediaVariant`s.
enum HLSVariantBuilder {
    private static let videoCodecPrefixes = ["avc1", "avc3", "hvc1", "hev1", "dvh1", "dvhe", "vp09", "vp9", "av01"]

    static func variants(from playlist: HLSPlaylist, playlistURL: URL, headers: [String: String]) -> [MediaVariant] {
        switch playlist {
        case .media(let media):
            return [MediaVariant(
                id: "hls-media",
                source: .hls(playlistURL),
                format: .hls,
                isLive: !media.isComplete,
                headers: headers
            )]
        case .multivariant(let multivariant):
            return variants(from: multivariant, headers: headers)
        }
    }

    private static func variants(from playlist: HLSMultivariantPlaylist, headers: [String: String]) -> [MediaVariant] {
        let audioRenditions = playlist.renditions.filter { $0.kind == .audio && $0.url != nil }
        let groupsWithSeparateAudio = Set(audioRenditions.map(\.groupID))

        var result: [MediaVariant] = []
        for (index, stream) in playlist.variants.enumerated() {
            let videoCodec = stream.codecs.first { codec in videoCodecPrefixes.contains { codec.hasPrefix($0) } }
            let audioCodec = stream.codecs.first { !videoCodecPrefixes.contains(where: $0.hasPrefix) }
            let hasVideo = videoCodec != nil || stream.height != nil || stream.codecs.isEmpty
            let needsSeparateAudio = stream.audioGroupID.map { groupsWithSeparateAudio.contains($0) } ?? false

            result.append(MediaVariant(
                id: "hls-\(index)-\(stream.bandwidth ?? 0)",
                source: .hls(stream.url),
                format: .hls,
                width: stream.width,
                height: stream.height,
                bitrate: stream.averageBandwidth ?? stream.bandwidth,
                frameRate: stream.frameRate,
                videoCodec: videoCodec,
                audioCodec: needsSeparateAudio ? nil : audioCodec,
                audioGroupID: needsSeparateAudio ? stream.audioGroupID : nil,
                hasVideo: hasVideo,
                hasAudio: !needsSeparateAudio && (audioCodec != nil || stream.codecs.isEmpty),
                headers: headers
            ))
        }

        for (index, rendition) in audioRenditions.enumerated() {
            guard let url = rendition.url else { continue }
            result.append(MediaVariant(
                id: "hls-audio-\(index)-\(rendition.groupID)",
                source: .hls(url),
                format: .hls,
                language: rendition.language,
                label: rendition.name,
                groupID: rendition.groupID,
                isDefault: rendition.isDefault && !rendition.characteristics.contains { $0.contains("describes-video") },
                hasVideo: false,
                hasAudio: true,
                headers: headers
            ))
        }
        return result
    }
}
