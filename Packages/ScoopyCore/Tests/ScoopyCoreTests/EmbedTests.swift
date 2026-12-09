import Foundation
import Testing
@testable import ScoopyCore

/// Stands in for yt-dlp and records what it was asked for.
private final class FakeBackend: ExternalExtractionBackend, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [ExtractionRequest] = []
    let preferredHosts: [String]
    let failingURLs: Set<URL>

    init(preferredHosts: [String] = ["youtube.com", "vimeo.com"], failingURLs: Set<URL> = []) {
        self.preferredHosts = preferredHosts
        self.failingURLs = failingURLs
    }

    func prefers(_ url: URL) -> Bool {
        preferredHosts.contains { url.host()?.hasSuffix($0) ?? false }
    }

    func extract(_ request: ExtractionRequest) async throws -> ExtractionResult {
        lock.withLock { requests.append(request) }
        if failingURLs.contains(request.url) { throw ScoopyError.loginRequired }
        let variant = MediaVariant(id: "v", source: .external(ExternalMedia(pageURL: request.url, formatSelector: "best")), format: .mp4, height: 1080)
        return ExtractionResult(title: "Original of \(request.url.absoluteString)", pageURL: request.url, variants: [variant], extractorID: "fake")
    }
}

@Suite("Embeds")
struct EmbedTests {
    @Test(arguments: [
        ("https://www.youtube.com/embed/aqz-KE-bpKQ?rel=0", "https://www.youtube.com/watch?v=aqz-KE-bpKQ"),
        ("https://www.youtube-nocookie.com/embed/jNQXAC9IVRw", "https://www.youtube.com/watch?v=jNQXAC9IVRw"),
        ("https://player.vimeo.com/video/76979871?h=8272103f6e", "https://vimeo.com/76979871/8272103f6e"),
        ("https://player.vimeo.com/video/76979871", "https://vimeo.com/76979871"),
        ("https://www.dailymotion.com/embed/video/x8abc12", "https://www.dailymotion.com/video/x8abc12"),
        ("https://www.loom.com/embed/0123456789abcdef0123456789abcdef", "https://www.loom.com/share/0123456789abcdef0123456789abcdef"),
        ("https://streamable.com/e/abc12", "https://streamable.com/abc12"),
        ("https://player.twitch.tv/?video=v123456&parent=example.com", "https://www.twitch.tv/videos/123456"),
        ("https://www.instagram.com/p/C1abcDEF/embed", "https://www.instagram.com/p/C1abcDEF/"),
        ("https://iframe.videodelivery.net/0123456789abcdef0123456789abcdef", "https://videodelivery.net/0123456789abcdef0123456789abcdef/manifest/video.m3u8")
    ])
    func resolvesOriginalVideos(embed: String, original: String) throws {
        let originals = try #require(EmbedResolver.originals(for: testURL(embed)))
        #expect(originals.first == testURL(original))
        // The embed itself stays available as the last resort.
        #expect(originals.last == testURL(embed))
    }

    @Test func ignoresOrdinaryPages() {
        #expect(!EmbedResolver.isEmbed(testURL("https://www.youtube.com/watch?v=aqz-KE-bpKQ")))
        #expect(!EmbedResolver.isEmbed(testURL("https://vimeo.com/76979871")))
        #expect(!EmbedResolver.isEmbed(testURL("https://example.com/embed/thing")))
        #expect(EmbedResolver.isEmbed(testURL("https://iframe.mediadelivery.net/embed/1234/0b1c2d3e-aaaa-bbbb-cccc-0123456789ab")))
    }

    @Test func findsEmbedsWrittenIntoScripts() {
        let html = #"<script>window.__STATE__={"lesson":{"video":"https:\/\/www.youtube-nocookie.com\/embed\/aqz-KE-bpKQ"}}</script><iframe src="//player.vimeo.com/video/123?h=abc"></iframe>"#
        let urls = EmbedResolver.embedURLs(in: html).map(\.absoluteString)
        #expect(urls.contains("https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ"))
        #expect(urls.contains("https://player.vimeo.com/video/123?h=abc"))
    }

    @Test func pageWithYouTubeEmbedResolvesTheOriginal() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://blog.example.com/lesson-1")
        http.register(page, text: """
        <html><head><title>Lesson 1</title></head><body>
        <iframe width="560" height="315" src="https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ?rel=0"></iframe>
        </body></html>
        """)
        let backend = FakeBackend()
        let result = try await ExtractionPipeline(http: http, externalBackend: { backend }).extract(ExtractionRequest(url: page))

        #expect(result.pageURL == testURL("https://www.youtube.com/watch?v=aqz-KE-bpKQ"))
        let request = try #require(backend.requests.first)
        #expect(request.url == testURL("https://www.youtube.com/watch?v=aqz-KE-bpKQ"))
        #expect(request.referer == page)
    }

    @Test func privateVimeoFallsBackToTheEmbedWithReferer() async throws {
        let http = MockHTTPClient()
        let embed = testURL("https://player.vimeo.com/video/76979871?h=8272103f6e")
        let backend = FakeBackend(failingURLs: [testURL("https://vimeo.com/76979871/8272103f6e")])
        let page = testURL("https://course.example.com/lesson")

        let result = try await ExtractionPipeline(http: http, externalBackend: { backend })
            .extract(ExtractionRequest(url: embed, referer: page))

        #expect(result.pageURL == embed)
        #expect(backend.requests.map(\.url) == [testURL("https://vimeo.com/76979871/8272103f6e"), embed])
        #expect(backend.requests.allSatisfy { $0.referer == page })
    }

    @Test func cloudflareEmbedsUseScoopysOwnHLSEngine() async throws {
        let http = MockHTTPClient()
        let manifest = testURL("https://videodelivery.net/0123456789abcdef0123456789abcdef/manifest/video.m3u8")
        http.register(manifest, body: try Fixture.data("master.m3u8"), mimeType: "application/vnd.apple.mpegurl")
        let backend = FakeBackend()

        let result = try await ExtractionPipeline(http: http, externalBackend: { backend })
            .extract(ExtractionRequest(url: testURL("https://iframe.videodelivery.net/0123456789abcdef0123456789abcdef")))

        #expect(result.extractorID == "hls")
        #expect(backend.requests.isEmpty)
    }
}
