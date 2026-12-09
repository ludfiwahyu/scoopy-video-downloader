import Foundation

/// A link the user asked to download, with the context it arrived with.
public struct IncomingLink: Hashable, Sendable {
    public let url: URL
    public let referer: URL?
    public let cookies: String?
    public let postProcessing: PostProcessingOption?

    public init(url: URL, referer: URL? = nil, cookies: String? = nil, postProcessing: PostProcessingOption? = nil) {
        self.url = url
        self.referer = referer
        self.cookies = cookies
        self.postProcessing = postProcessing
    }

    public var extractionRequest: ExtractionRequest {
        ExtractionRequest(url: url, referer: referer, cookies: cookies)
    }
}

/// Normalizes raw input (pasted text, dropped items, `scoopy://` URLs) into links.
public enum LinkIntake {
    public static let urlScheme = "scoopy"

    /// Finds every web link in free-form text. Bare domains get `https://`.
    public static func links(in text: String) -> [IncomingLink] {
        var seen = Set<URL>()
        var links: [IncomingLink] = []
        let tokens = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        for token in tokens {
            let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()[],;"))
            guard let url = normalizedURL(trimmed), seen.insert(url).inserted else { continue }
            if url.scheme == urlScheme, let link = link(fromSchemeURL: url) {
                links.append(link)
            } else if url.scheme == "http" || url.scheme == "https" {
                links.append(IncomingLink(url: url))
            }
        }
        return links
    }

    /// Parses `scoopy://add?url=…&referer=…&cookies=…&postprocessing=mp4|audio`.
    public static func link(fromSchemeURL url: URL) -> IncomingLink? {
        guard url.scheme == urlScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value?.nonEmpty
        }
        guard let target = value("url").flatMap(normalizedURL), target.scheme?.hasPrefix("http") == true else {
            return nil
        }
        return IncomingLink(
            url: target,
            referer: value("referer").flatMap(URL.init(string:)),
            cookies: value("cookies"),
            postProcessing: value("postprocessing").flatMap(PostProcessingOption.init(schemeValue:))
        )
    }

    /// Builds a `scoopy://` URL. Used by the Safari extension and tests.
    public static func schemeURL(for link: IncomingLink) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "add"
        var items = [URLQueryItem(name: "url", value: link.url.absoluteString)]
        if let referer = link.referer { items.append(URLQueryItem(name: "referer", value: referer.absoluteString)) }
        if let cookies = link.cookies { items.append(URLQueryItem(name: "cookies", value: cookies)) }
        if let option = link.postProcessing { items.append(URLQueryItem(name: "postprocessing", value: option.schemeValue)) }
        components.queryItems = items
        return components.url
    }

    static func normalizedURL(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           ["http", "https", urlScheme].contains(scheme) {
            return url
        }
        // Accept bare domains like "example.com/video" but not arbitrary words.
        let looksLikeDomain = text.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+(/.*)?$"#, options: .regularExpression) != nil
        return looksLikeDomain ? URL(string: "https://\(text)") : nil
    }
}
