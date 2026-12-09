import Foundation

/// A media URL spotted somewhere (HTML, JSON, network traffic) before it has been inspected.
public struct MediaCandidate: Hashable, Sendable {
    public let url: URL
    public let format: MediaFormat?
    public let height: Int?
    public let width: Int?
    public let label: String?

    public init(url: URL, format: MediaFormat? = nil, height: Int? = nil, width: Int? = nil, label: String? = nil) {
        self.url = url
        self.format = format ?? MediaFormat(url: url)
        self.height = height
        self.width = width
        self.label = label
    }
}

/// Expands candidates into variants: fetches HLS/DASH manifests, keeps files as-is.
public struct MediaResolver: Sendable {
    private let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    /// Resolves every candidate; failures of individual candidates are logged and skipped,
    /// unless all candidates failed with the same user-relevant error (e.g. DRM).
    public func variants(for candidates: [MediaCandidate], headers: [String: String]) async throws -> [MediaVariant] {
        var collected: [MediaVariant] = []
        var lastError: Error?
        var seen = Set<URL>()

        for (index, candidate) in candidates.enumerated() where seen.insert(candidate.url).inserted {
            do {
                let resolved = try await variants(for: candidate, headers: headers)
                collected += resolved.map { variant in
                    var unique = variant
                    unique.id = "\(index)-\(variant.id)"
                    return unique
                }
            } catch {
                Log.extraction.info("Skipping candidate \(candidate.url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
                lastError = error
            }
        }

        if collected.isEmpty, let lastError {
            throw lastError
        }
        return collected
    }

    public func variants(for candidate: MediaCandidate, headers: [String: String]) async throws -> [MediaVariant] {
        switch candidate.format {
        case .hls:
            let (text, response) = try await http.getText(candidate.url, headers: headers)
            let playlist = try HLSParser.parse(text, baseURL: response.url ?? candidate.url)
            return HLSVariantBuilder.variants(from: playlist, playlistURL: response.url ?? candidate.url, headers: headers)
        case .dash:
            let (data, response) = try await http.get(candidate.url, headers: headers)
            return try DASHParser.parse(data, manifestURL: response.url ?? candidate.url, headers: headers)
        case .vtt, .srt:
            return []
        default:
            let format = candidate.format ?? .mp4
            return [MediaVariant(
                id: "file",
                source: .http(candidate.url),
                format: format,
                width: candidate.width,
                height: candidate.height,
                label: candidate.label,
                hasVideo: format.kind != .audio,
                hasAudio: true,
                headers: headers
            )]
        }
    }
}
