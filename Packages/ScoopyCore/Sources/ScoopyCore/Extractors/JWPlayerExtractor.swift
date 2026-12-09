import Foundation

/// Extracts media hosted on JW Player via its public Delivery API (`cdn.jwplayer.com/v2/media/{id}`).
public struct JWPlayerExtractor: MediaExtractor {
    public static let id = "jwplayer"
    public static let priority = ExtractorPriority.site

    private let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    // MARK: - Recognition

    private static let hosts = ["jwplayer.com", "jwplatform.com"]

    /// Matches media IDs in JW URLs such as `/v2/media/AbCd1234`, `/players/AbCd1234-XyZ.html`,
    /// `/previews/AbCd1234`, `/videos/AbCd1234.mp4` or `/manifests/AbCd1234.m3u8`.
    private static let idPattern =
        #"(?:jwplayer|jwplatform)\.com/(?:v2/media|players|previews|videos|manifests|feeds)/(?<id>[A-Za-z0-9]{8})(?![A-Za-z0-9])"#

    public static func canHandle(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), hosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else {
            return false
        }
        return mediaIDs(in: url.absoluteString).isEmpty == false
    }

    /// All JW media IDs referenced in a piece of text (URL, HTML, script).
    static func mediaIDs(in text: String) -> [String] {
        var seen = Set<String>()
        return TextPatterns.values(of: "id", pattern: idPattern, in: text.unescapingJSONSlashes, options: [])
            .filter { seen.insert($0).inserted }
    }

    // MARK: - Extraction

    public func extract(from request: ExtractionRequest) async throws -> ExtractionResult {
        guard let mediaID = Self.mediaIDs(in: request.url.absoluteString).first else {
            throw ScoopyError.noMediaFound
        }
        return try await extract(mediaID: mediaID, request: request)
    }

    func extract(mediaID: String, request: ExtractionRequest) async throws -> ExtractionResult {
        guard let apiURL = URL(string: "https://cdn.jwplayer.com/v2/media/\(mediaID)") else {
            throw ScoopyError.noMediaFound
        }
        var headers = request.headers
        headers["Accept"] = "application/json"
        let (data, _) = try await http.get(apiURL, headers: headers)
        let response = try JSONDecoder().decode(DeliveryResponse.self, from: data)
        guard let item = response.playlist.first else { throw ScoopyError.noMediaFound }

        let mediaHeaders = request.headers
        var variants: [MediaVariant] = []
        let resolver = MediaResolver(http: http)

        for (index, source) in (item.sources ?? []).enumerated() {
            guard let url = URL(string: source.file) else { continue }
            let format = source.type.flatMap(MediaFormat.init(mimeType:)) ?? MediaFormat(url: url) ?? .mp4
            if format == .hls || format == .dash {
                let resolved = (try? await resolver.variants(for: MediaCandidate(url: url, format: format), headers: mediaHeaders)) ?? []
                variants += resolved.map { variant in
                    var unique = variant
                    unique.id = "jw-\(index)-\(variant.id)"
                    return unique
                }
            } else {
                let isAudio = format.kind == .audio
                variants.append(MediaVariant(
                    id: "jw-\(index)",
                    source: .http(url),
                    format: format,
                    width: isAudio ? nil : source.width,
                    height: isAudio ? nil : source.height,
                    bitrate: source.bitrate,
                    label: source.label,
                    estimatedSize: source.filesize,
                    hasVideo: !isAudio,
                    hasAudio: true,
                    headers: mediaHeaders
                ))
            }
        }

        guard !variants.isEmpty else { throw ScoopyError.noMediaFound }

        let subtitles = (item.tracks ?? [])
            .filter { $0.kind == "captions" || $0.kind == "subtitles" }
            .compactMap { track -> SubtitleTrack? in
                guard let url = URL(string: track.file) else { return nil }
                return SubtitleTrack(url: url, language: track.language, label: track.label, format: MediaFormat(url: url) ?? .vtt)
            }

        return ExtractionResult(
            title: item.title?.nonEmpty ?? response.title?.nonEmpty ?? mediaID,
            pageURL: request.referer ?? request.url,
            thumbnailURL: item.image.flatMap(URL.init(string:)),
            variants: variants,
            subtitles: subtitles,
            extractorID: Self.id
        )
    }
}

// MARK: - Delivery API payload

private struct DeliveryResponse: Decodable {
    let title: String?
    let playlist: [Item]

    struct Item: Decodable {
        let title: String?
        let image: String?
        let sources: [Source]?
        let tracks: [Track]?
    }

    struct Source: Decodable {
        let file: String
        let type: String?
        let label: String?
        let width: Int?
        let height: Int?
        let bitrate: Int?
        let filesize: Int64?
    }

    struct Track: Decodable {
        let file: String
        let kind: String?
        let label: String?
        let language: String?
    }
}
