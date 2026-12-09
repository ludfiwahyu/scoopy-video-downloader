import Foundation

/// Everything an extractor needs to know about a link.
public struct ExtractionRequest: Sendable {
    public let url: URL
    public let referer: URL?
    public let cookies: String?
    /// Page HTML when the caller already has it (e.g. from the guided browser).
    public let pageSource: String?

    public init(url: URL, referer: URL? = nil, cookies: String? = nil, pageSource: String? = nil) {
        self.url = url
        self.referer = referer
        self.cookies = cookies
        self.pageSource = pageSource
    }

    /// Headers that should accompany every request made on behalf of this link.
    public var headers: [String: String] {
        var headers: [String: String] = [:]
        if let referer {
            headers["Referer"] = referer.absoluteString
        }
        if let cookies, !cookies.isEmpty {
            headers["Cookie"] = cookies
        }
        return headers
    }

    public func with(url newURL: URL, referer newReferer: URL?) -> ExtractionRequest {
        ExtractionRequest(url: newURL, referer: newReferer ?? referer, cookies: cookies, pageSource: nil)
    }
}

/// The media found behind a link.
public struct ExtractionResult: Hashable, Codable, Sendable {
    public var title: String
    public var pageURL: URL
    public var thumbnailURL: URL?
    public var variants: [MediaVariant]
    public var subtitles: [SubtitleTrack]
    public var extractorID: String

    public init(
        title: String,
        pageURL: URL,
        thumbnailURL: URL? = nil,
        variants: [MediaVariant],
        subtitles: [SubtitleTrack] = [],
        extractorID: String
    ) {
        self.title = title
        self.pageURL = pageURL
        self.thumbnailURL = thumbnailURL
        self.variants = variants
        self.subtitles = subtitles
        self.extractorID = extractorID
    }

    /// Display name of the site, e.g. "example.com".
    public var siteName: String {
        let host = pageURL.host() ?? pageURL.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
