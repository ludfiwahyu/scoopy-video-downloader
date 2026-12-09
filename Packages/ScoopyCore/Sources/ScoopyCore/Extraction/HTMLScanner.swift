import Foundation

/// What a quick scan of a web page found.
struct PageScan: Sendable {
    var title: String?
    var thumbnailURL: URL?
    var candidates: [MediaCandidate] = []
    var subtitles: [SubtitleTrack] = []
    var iframeURLs: [URL] = []
    /// Embedded players (YouTube, Vimeo, …) whose original video can be looked up.
    var embedURLs: [URL] = []
}

/// Finds media references in HTML without executing scripts.
public enum HTMLScanner {

    static func scan(_ html: String, pageURL: URL) -> PageScan {
        var scan = PageScan()
        let metas = tags(named: "meta", in: html)

        let rawTitle = metaContent(["og:title", "twitter:title"], in: metas)?.decodingHTMLEntities
            ?? TextPatterns.firstValue(of: "t", pattern: #"<title[^>]*>(?<t>[^<]+)</title>"#, in: html)?
                .decodingHTMLEntities.nonEmpty
        let siteName = metaContent(["og:site_name"], in: metas)?.decodingHTMLEntities
        scan.title = rawTitle.map { removingSiteSuffix(from: $0, host: pageURL.host() ?? "", siteName: siteName) }
        scan.thumbnailURL = metaContent(["og:image", "twitter:image"], in: metas).flatMap { pageURL.resolving($0) }

        var candidates: [MediaCandidate] = []

        var embeds: [URL] = []

        // 1. Open Graph / Twitter player metadata. Players go to the embed list, files stay media.
        for key in ["og:video:secure_url", "og:video:url", "og:video", "twitter:player", "twitter:player:stream"] {
            if let value = metaContent([key], in: metas), let url = pageURL.resolving(value) {
                if EmbedResolver.isEmbed(url) {
                    embeds.append(url)
                    continue
                }
                guard key != "twitter:player" else { continue }
                let type = metas.first { ($0["property"] ?? $0["name"]) == "og:video:type" }?["content"]
                candidates.append(MediaCandidate(url: url, format: type.flatMap(MediaFormat.init(mimeType:))))
            }
        }

        // 2. <video>, <audio> and nested <source> elements.
        for tag in tags(named: "video", in: html) + tags(named: "audio", in: html) {
            if let src = tag["src"], let url = pageURL.resolving(src) {
                candidates.append(MediaCandidate(url: url))
            }
        }
        for tag in tags(named: "source", in: html) {
            guard let src = tag["src"] ?? tag["data-src"], let url = pageURL.resolving(src) else { continue }
            let height = ["data-height", "height", "res", "size", "data-res", "data-quality", "label"]
                .lazy.compactMap { tag[$0].flatMap(leadingNumber) }.first
            candidates.append(MediaCandidate(
                url: url,
                format: tag["type"].flatMap(MediaFormat.init(mimeType:)),
                height: height,
                width: tag["data-width"].flatMap(leadingNumber),
                label: tag["label"] ?? tag["title"] ?? tag["data-transcodekey"]
            ))
        }

        // 3. Subtitle tracks.
        for tag in tags(named: "track", in: html) where ["subtitles", "captions"].contains(tag["kind"]?.lowercased() ?? "subtitles") {
            guard let src = tag["src"], let url = pageURL.resolving(src) else { continue }
            scan.subtitles.append(SubtitleTrack(
                url: url,
                language: tag["srclang"],
                label: tag["label"],
                format: MediaFormat(url: url) ?? .vtt
            ))
        }

        // 4. Media URLs anywhere in markup or inline scripts (JSON-LD, player configs).
        let unescaped = html.unescapingJSONSlashes
        let urlPattern = #"(?<u>https?://[^"'\s<>()\\]+?\.(?:m3u8|mpd|mp4|m4v|webm|mov|m4a|mp3)(?:\?[^"'\s<>\\]*)?)(?=["'\s<>\\,;)]|$)"#
        for match in TextPatterns.values(of: "u", pattern: urlPattern, in: unescaped) {
            if let url = URL(string: match.decodingHTMLEntities) {
                candidates.append(MediaCandidate(url: url))
            }
        }

        scan.candidates = deduplicated(candidates.filter { !isLikelySegment($0.url) })

        // 5. Embedded players: known ones are resolved to their original video, other iframes
        //    are followed as pages.
        let iframes = tags(named: "iframe", in: html)
            .compactMap { ($0["src"] ?? $0["data-src"]).flatMap { pageURL.resolving($0) } }
            .filter { $0.scheme?.hasPrefix("http") == true }
        embeds += iframes.filter(EmbedResolver.isEmbed)
        embeds += EmbedResolver.embedURLs(in: html)
        var seenEmbeds = Set<URL>()
        scan.embedURLs = embeds.filter { seenEmbeds.insert($0).inserted }
        scan.iframeURLs = iframes.filter { !EmbedResolver.isEmbed($0) }

        return scan
    }

    // MARK: - Web apps

    /// A small HTML shell whose content is rendered by JavaScript (React, Vue, Next…).
    /// Such pages only reveal their video inside a real browser session.
    static func isScriptRenderedShell(_ html: String) -> Bool {
        guard html.utf8.count < 40_000 else { return false }
        let lowered = html.lowercased()
        let hasModuleScript = lowered.contains("type=\"module\"") || lowered.contains("/_next/") || lowered.contains("/_nuxt/")
        let hasMountPoint = ["id=\"root\"", "id=\"app\"", "id=\"__next\"", "id=\"__nuxt\""].contains { lowered.contains($0) }
        return hasModuleScript || hasMountPoint
    }

    // MARK: - Titles

    /// "Great Talk - Example Videos" on example.com → "Great Talk". Only strips the suffix when
    /// every word in it appears in the host, so real titles containing dashes stay intact.
    static func removingSiteSuffix(from title: String, host: String, siteName: String? = nil) -> String {
        let host = host.lowercased()
        for separator in [" - ", " | ", " – ", " — ", " : "] {
            guard let range = title.range(of: separator, options: .backwards) else { continue }
            let suffix = title[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if let siteName, suffix.caseInsensitiveCompare(siteName) == .orderedSame {
                return String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            let suffixWords = suffix.lowercased()
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
            if !suffixWords.isEmpty, suffixWords.allSatisfy({ host.contains($0) }) {
                return String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        return title
    }

    // MARK: - Segment filtering

    /// Heuristic for URLs that are pieces of a stream rather than a whole file.
    public static func isLikelySegment(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if ["ts", "m4s", "cmfv", "cmfa"].contains(url.pathExtension.lowercased()) { return true }
        return TextPatterns.firstValue(
            of: "n",
            pattern: #"^(?<n>(?:seg|segment|chunk|frag|fragment|part)[-_]?\d+)"#,
            in: name
        ) != nil
    }

    // MARK: - Tag parsing

    /// Returns attribute maps for each opening tag with the given name.
    static func tags(named name: String, in html: String) -> [[String: String]] {
        let tagPattern = "<\(name)\\b(?<attrs>[^>]*)>"
        return TextPatterns.values(of: "attrs", pattern: tagPattern, in: html).map(attributes)
    }

    static func attributes(_ text: String) -> [String: String] {
        let pattern = #"(?<k>[A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"(?<dq>[^"]*)"|'(?<sq>[^']*)'|(?<bare>[^\s"'>]+))"#
        var result: [String: String] = [:]
        for match in TextPatterns.matches(of: pattern, in: text) {
            guard let key = match["k"]?.lowercased() else { continue }
            result[key] = (match["dq"] ?? match["sq"] ?? match["bare"] ?? "").decodingHTMLEntities
        }
        return result
    }

    private static func metaContent(_ keys: [String], in metas: [[String: String]]) -> String? {
        for key in keys {
            if let meta = metas.first(where: { ($0["property"] ?? $0["name"] ?? $0["itemprop"])?.lowercased() == key }),
               let content = meta["content"]?.nonEmpty {
                return content
            }
        }
        return nil
    }

    private static func leadingNumber(_ text: String) -> Int? {
        TextPatterns.firstValue(of: "n", pattern: #"(?<n>\d{3,4})"#, in: text).flatMap { Int($0) }
    }

    private static func deduplicated(_ candidates: [MediaCandidate]) -> [MediaCandidate] {
        var seen = Set<URL>()
        return candidates.filter { seen.insert($0.url).inserted }
    }
}
