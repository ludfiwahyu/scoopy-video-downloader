import Foundation

/// Recognises embedded video players and points back to the original video they show.
///
/// A page often doesn't host its video: it embeds a player from YouTube, Vimeo, Bunny… The
/// player URL (`youtube.com/embed/ID`) is rarely the best thing to download from; the original
/// (`youtube.com/watch?v=ID`) has the real title, every quality and its audio tracks.
public enum EmbedResolver {

    /// Where to look for the original video, best first. The embed URL itself is kept as the
    /// last option, because some players (private Vimeo, Wistia, Bunny) only work through it.
    /// Returns `nil` when `url` isn't a known embed.
    public static func originals(for url: URL) -> [URL]? {
        guard let host = url.host()?.lowercased() else { return nil }
        let path = url.path(percentEncoded: false)
        let segments = path.split(separator: "/").map(String.init)
        let query = queryItems(of: url)

        func urls(_ strings: [String?]) -> [URL] {
            strings.compactMap { $0.flatMap(URL.init(string:)) } + [url]
        }

        // YouTube: /embed/ID, /v/ID
        if host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com"),
           segments.count >= 2, ["embed", "v"].contains(segments[0]), isYouTubeID(segments[1]) {
            return urls(["https://www.youtube.com/watch?v=\(segments[1])"])
        }
        // Vimeo: player.vimeo.com/video/ID?h=HASH (unlisted videos need the hash)
        if host == "player.vimeo.com", segments.count >= 2, segments[0] == "video", Int(segments[1]) != nil {
            if let hash = query["h"] {
                return urls(["https://vimeo.com/\(segments[1])/\(hash)"])
            }
            return urls(["https://vimeo.com/\(segments[1])"])
        }
        // Dailymotion: /embed/video/ID, geo.dailymotion.com/player.html?video=ID
        if host.hasSuffix("dailymotion.com") {
            if segments.count >= 3, segments[0] == "embed", segments[1] == "video" {
                return urls(["https://www.dailymotion.com/video/\(segments[2])"])
            }
            if let id = query["video"] {
                return urls(["https://www.dailymotion.com/video/\(id)"])
            }
        }
        // Loom: /embed/ID
        if host.hasSuffix("loom.com"), segments.count >= 2, segments[0] == "embed" {
            return urls(["https://www.loom.com/share/\(segments[1])"])
        }
        // Streamable: /e/ID, /o/ID
        if host.hasSuffix("streamable.com"), segments.count >= 2, ["e", "o"].contains(segments[0]) {
            return urls(["https://streamable.com/\(segments[1])"])
        }
        // Twitch: player.twitch.tv/?video=v123 or ?clip=X, clips.twitch.tv/embed?clip=X
        if host == "player.twitch.tv" || host == "clips.twitch.tv" {
            if let video = query["video"] {
                return urls(["https://www.twitch.tv/videos/\(video.hasPrefix("v") ? String(video.dropFirst()) : video)"])
            }
            if let clip = query["clip"] {
                return urls(["https://clips.twitch.tv/\(clip)"])
            }
        }
        // Instagram: /p/ID/embed, /reel/ID/embed
        if host.hasSuffix("instagram.com"), segments.count >= 3, ["p", "reel", "tv"].contains(segments[0]), segments.last == "embed" {
            return urls(["https://www.instagram.com/\(segments[0])/\(segments[1])/"])
        }
        // Facebook: plugins/video.php?href=<original>
        if host.hasSuffix("facebook.com"), path.hasPrefix("/plugins/video.php"), let href = query["href"] {
            return urls([href])
        }
        // Cloudflare Stream: public videos expose an HLS manifest Scoopy can read itself.
        if host == "iframe.videodelivery.net", let id = segments.first, isCloudflareID(id) {
            return urls(["https://videodelivery.net/\(id)/manifest/video.m3u8"])
        }
        if host.hasSuffix(".cloudflarestream.com"), let id = segments.first, isCloudflareID(id) {
            return urls(["https://\(host)/\(id)/manifest/video.m3u8"])
        }
        // Players that are only reachable through their embed URL.
        let embedOnly = [
            ("iframe.mediadelivery.net", ["embed", "play"]),
            ("player.mediadelivery.net", ["embed", "play"]),
            ("fast.wistia.net", ["embed"]),
            ("fast.wistia.com", ["embed"]),
            ("cdn.jwplayer.com", ["players", "previews"]),
            ("content.jwplatform.com", ["players", "previews"]),
            ("www.tiktok.com", ["embed"])
        ]
        if embedOnly.contains(where: { host == $0.0 && $0.1.contains(segments.first ?? "") }) {
            return [url]
        }
        return nil
    }

    public static func isEmbed(_ url: URL) -> Bool {
        originals(for: url) != nil
    }

    /// Embed URLs written anywhere in a page: iframes, scripts, JSON state of web apps.
    static func embedURLs(in text: String) -> [URL] {
        let pattern = #"(?<u>(?:https?:)?//(?:www\.)?(?:youtube(?:-nocookie)?\.com/embed/[A-Za-z0-9_-]{11}|player\.vimeo\.com/video/\d+(?:\?h=[0-9a-f]+)?|(?:www\.)?dailymotion\.com/embed/video/[A-Za-z0-9]+|fast\.wistia\.(?:net|com)/embed/(?:iframe|medias)/[A-Za-z0-9]+|(?:iframe|player)\.mediadelivery\.net/(?:embed|play)/\d+/[0-9a-f-]{36}|(?:www\.)?loom\.com/embed/[0-9a-f]{32}|streamable\.com/[eo]/[A-Za-z0-9]+|iframe\.videodelivery\.net/[0-9a-f]{32}|customer-[a-z0-9]+\.cloudflarestream\.com/[0-9a-f]{32}/iframe))"#
        var seen = Set<URL>()
        return TextPatterns.values(of: "u", pattern: pattern, in: text.unescapingJSONSlashes)
            .compactMap { URL(string: $0.hasPrefix("//") ? "https:" + $0 : $0) }
            .filter { seen.insert($0).inserted }
    }

    // MARK: - Helpers

    private static func isYouTubeID(_ value: String) -> Bool {
        value.count == 11 && value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private static func isCloudflareID(_ value: String) -> Bool {
        value.count == 32 && value.allSatisfy(\.isHexDigit)
    }

    private static func queryItems(of url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}
