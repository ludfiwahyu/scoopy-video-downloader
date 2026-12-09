import Foundation

/// Extracts video from MediaWiki file pages (Wikimedia Commons, Wikipedia) using the public
/// `prop=videoinfo` API, which reports the original file and every transcode with its size.
public struct WikimediaExtractor: MediaExtractor {
    public static let id = "wikimedia"
    public static let priority = ExtractorPriority.site

    private let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    // MARK: - Recognition

    private static let hosts = ["wikimedia.org", "wikipedia.org"]

    public static func canHandle(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), hosts.contains(where: { host.hasSuffix($0) }) else { return false }
        return fileTitle(in: url) != nil
    }

    /// `File:Name.webm` from `/wiki/File:Name.webm` (any language's namespace prefix is accepted).
    static func fileTitle(in url: URL) -> String? {
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix("/wiki/") else { return nil }
        let title = String(path.dropFirst("/wiki/".count))
        guard let colon = title.firstIndex(of: ":"), colon != title.startIndex,
              let format = MediaFormat(pathExtension: (title as NSString).pathExtension),
              format.kind == .video || format.kind == .audio else { return nil }
        return title
    }

    // MARK: - Extraction

    public func extract(from request: ExtractionRequest) async throws -> ExtractionResult {
        guard let title = Self.fileTitle(in: request.url), let host = request.url.host(),
              var components = URLComponents(string: "https://\(host)/w/api.php") else {
            throw ScoopyError.noMediaFound
        }
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
            URLQueryItem(name: "titles", value: title),
            URLQueryItem(name: "prop", value: "videoinfo"),
            URLQueryItem(name: "viprop", value: "url|size|mime|derivatives"),
            URLQueryItem(name: "viurlwidth", value: "640")
        ]
        guard let apiURL = components.url else { throw ScoopyError.noMediaFound }

        let (data, _) = try await http.get(apiURL, headers: ["Accept": "application/json"])
        let response = try JSONDecoder().decode(APIResponse.self, from: data)
        guard let page = response.query.pages.first, let info = page.videoinfo?.first else {
            throw ScoopyError.noMediaFound
        }

        var variants: [MediaVariant] = []
        if let original = URL(string: info.url).map(Self.removingTracking) {
            let format = info.mime.flatMap(MediaFormat.init(mimeType:)) ?? MediaFormat(url: original) ?? .webm
            variants.append(MediaVariant(
                id: "wikimedia-original",
                source: .http(original),
                format: format,
                width: info.width,
                height: info.height,
                label: String(localized: "Original"),
                estimatedSize: info.size,
                hasVideo: format.kind == .video,
                hasAudio: true
            ))
        }
        for derivative in info.derivatives ?? [] {
            guard let url = URL(string: derivative.src) else { continue }
            let format = derivative.type.flatMap(MediaFormat.init(mimeType:)) ?? MediaFormat(url: url) ?? .webm
            // Audio-only derivatives (e.g. .ogg/.mp3 of an audio file) have no dimensions.
            let isVideo = format.kind == .video && derivative.height != nil
            variants.append(MediaVariant(
                id: "wikimedia-\(derivative.transcodekey ?? url.lastPathComponent)",
                source: .http(url),
                format: format,
                width: derivative.width,
                height: derivative.height,
                bitrate: derivative.bandwidth,
                label: derivative.transcodekey,
                hasVideo: isVideo,
                hasAudio: true
            ))
        }
        guard !variants.isEmpty else { throw ScoopyError.noMediaFound }

        return ExtractionResult(
            title: Self.displayTitle(page.title),
            pageURL: request.url,
            thumbnailURL: info.thumburl.flatMap(URL.init(string:)).map(Self.removingTracking),
            variants: variants,
            extractorID: Self.id
        )
    }

    /// "File:Festival Ogoh Ogoh Bali.webm" → "Festival Ogoh Ogoh Bali".
    static func displayTitle(_ title: String) -> String {
        var name = title
        if let colon = name.firstIndex(of: ":") {
            name = String(name[name.index(after: colon)...])
        }
        name = (name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        return name.nonEmpty ?? title
    }

    /// The API appends analytics parameters to file URLs; they aren't needed to download.
    private static func removingTracking(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = components.queryItems?.filter { !$0.name.hasPrefix("utm_") }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.url ?? url
    }
}

// MARK: - API payload

private struct APIResponse: Decodable {
    let query: Query

    struct Query: Decodable {
        let pages: [Page]
    }

    struct Page: Decodable {
        let title: String
        let videoinfo: [VideoInfo]?
    }

    struct VideoInfo: Decodable {
        let url: String
        let mime: String?
        let size: Int64?
        let width: Int?
        let height: Int?
        let thumburl: String?
        let derivatives: [Derivative]?
    }

    struct Derivative: Decodable {
        let src: String
        let type: String?
        let transcodekey: String?
        let width: Int?
        let height: Int?
        let bandwidth: Int?
    }
}
