import Foundation

/// Handles links that point straight at an HLS playlist (`.m3u8`).
public struct HLSManifestExtractor: MediaExtractor {
    public static let id = "hls"
    public static let priority = ExtractorPriority.manifest

    private let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    public static func canHandle(_ url: URL) -> Bool {
        MediaFormat(url: url) == .hls
    }

    public func extract(from request: ExtractionRequest) async throws -> ExtractionResult {
        let variants = try await MediaResolver(http: http)
            .variants(for: MediaCandidate(url: request.url, format: .hls), headers: request.headers)
        return ExtractionResult(
            title: request.url.deletingPathExtension().lastPathComponent,
            pageURL: request.referer ?? request.url,
            variants: variants,
            extractorID: Self.id
        )
    }
}

/// Handles links that point straight at a DASH manifest (`.mpd`).
public struct DASHManifestExtractor: MediaExtractor {
    public static let id = "dash"
    public static let priority = ExtractorPriority.manifest

    private let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    public static func canHandle(_ url: URL) -> Bool {
        MediaFormat(url: url) == .dash
    }

    public func extract(from request: ExtractionRequest) async throws -> ExtractionResult {
        let variants = try await MediaResolver(http: http)
            .variants(for: MediaCandidate(url: request.url, format: .dash), headers: request.headers)
        return ExtractionResult(
            title: request.url.deletingPathExtension().lastPathComponent,
            pageURL: request.referer ?? request.url,
            variants: variants,
            extractorID: Self.id
        )
    }
}

/// Handles links to progressive media files (`.mp4`, `.mp3`, …).
public struct DirectFileExtractor: MediaExtractor {
    public static let id = "direct"
    public static let priority = ExtractorPriority.direct

    public init(http: any HTTPClient) {}

    public static func canHandle(_ url: URL) -> Bool {
        guard let format = MediaFormat(url: url) else { return false }
        return format != .hls && format != .dash && format.kind != .subtitle
    }

    public func extract(from request: ExtractionRequest) async throws -> ExtractionResult {
        let format = MediaFormat(url: request.url) ?? .mp4
        return Self.result(for: request, format: format)
    }

    /// Builds a single-variant result for a direct file, also used when content sniffing finds media.
    static func result(for request: ExtractionRequest, format: MediaFormat, size: Int64? = nil) -> ExtractionResult {
        let title = request.url.deletingPathExtension().lastPathComponent.removingPercentEncoding
            ?? request.url.lastPathComponent
        let variant = MediaVariant(
            id: "direct",
            source: .http(request.url),
            format: format,
            estimatedSize: size,
            hasVideo: format.kind == .video,
            hasAudio: true,
            headers: request.headers
        )
        return ExtractionResult(
            title: title.nonEmpty ?? String(localized: "Untitled"),
            pageURL: request.referer ?? request.url,
            variants: [variant],
            extractorID: id
        )
    }
}
