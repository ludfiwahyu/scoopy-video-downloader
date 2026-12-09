import Foundation
import Testing
@testable import ScoopyCore

@Suite("Extraction")
struct ExtractionTests {

    // MARK: - HTML scanning

    @Test func scansPageForMediaAndMetadata() throws {
        let page = testURL("https://www.example.com/videos/sunset")
        let scan = HTMLScanner.scan(try Fixture.text("page_video.html"), pageURL: page)

        #expect(scan.title == "Sunset over Bali & Lombok")
        #expect(scan.thumbnailURL == testURL("https://img.example.com/thumb.jpg"))

        let urls = scan.candidates.map(\.url.absoluteString)
        #expect(urls.contains("https://www.example.com/media/sunset-1080.mp4"))
        #expect(urls.contains("https://www.example.com/media/sunset-480.webm"))
        // JSON-escaped URL with query from JSON-LD.
        #expect(urls.contains("https://cdn.example.com/hls/master.m3u8?token=abc&x=1"))
        // Stream segments are ignored.
        #expect(!urls.contains { $0.hasSuffix("segment12.ts") })

        let mp4 = try #require(scan.candidates.first { $0.url.lastPathComponent == "sunset-1080.mp4" })
        #expect(mp4.height == 1080)
        #expect(mp4.format == .mp4)
        let webm = try #require(scan.candidates.first { $0.url.lastPathComponent == "sunset-480.webm" })
        #expect(webm.height == 480)

        #expect(scan.subtitles.first?.language == "id")
        #expect(scan.subtitles.first?.url == testURL("https://www.example.com/subs/sunset.id.vtt"))
    }

    @Test(arguments: [
        ("https://cdn.example.com/a/segment12.ts", true),
        ("https://cdn.example.com/a/chunk-3.m4s", true),
        ("https://cdn.example.com/a/frag_10", true),
        ("https://cdn.example.com/a/movie.mp4", false),
        ("https://cdn.example.com/a/segments-overview.mp4", false)
    ])
    func recognisesStreamSegments(url: String, isSegment: Bool) {
        #expect(HTMLScanner.isLikelySegment(URL(string: url)!) == isSegment)
    }

    // MARK: - Registry

    @Test func registryPicksExtractorsByURL() {
        let registry = ExtractorRegistry.standard
        #expect(registry.extractorType(for: testURL("https://cdn.jwplayer.com/players/Ab12Cd34-XyZ12345.html"))?.id == "jwplayer")
        #expect(registry.extractorType(for: testURL("https://x.example.com/live/master.m3u8?t=1"))?.id == "hls")
        #expect(registry.extractorType(for: testURL("https://x.example.com/v/manifest.mpd"))?.id == "dash")
        #expect(registry.extractorType(for: testURL("https://x.example.com/v/clip.mp4"))?.id == "direct")
        #expect(registry.extractorType(for: testURL("https://x.example.com/watch?v=1")) == nil)
    }

    @Test func registryOrdersByPriority() {
        let registry = ExtractorRegistry([DirectFileExtractor.self, HLSManifestExtractor.self, JWPlayerExtractor.self])
        #expect(registry.extractorTypes.map { $0.id } == ["jwplayer", "hls", "direct"])
    }

    // MARK: - Pipeline

    @Test func pipelineExtractsGenericPage() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://www.example.com/videos/sunset")
        http.register(page, text: try Fixture.text("page_video.html"))
        http.register(testURL("https://cdn.example.com/hls/master.m3u8?token=abc&x=1"), body: try Fixture.data("master.m3u8"), mimeType: "application/vnd.apple.mpegurl")

        let result = try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page, cookies: "session=1"))

        #expect(result.extractorID == "generic")
        #expect(result.title == "Sunset over Bali & Lombok")
        #expect(result.siteName == "example.com")
        #expect(result.subtitles.count == 1)
        // 2 files + 3 HLS video + 2 HLS audio renditions.
        #expect(result.variants.count == 7)
        #expect(Set(result.variants.map(\.id)).count == result.variants.count)
        #expect(result.variants.allSatisfy { $0.headers["Referer"] == page.absoluteString && $0.headers["Cookie"] == "session=1" })
    }

    @Test func pipelineFollowsJWPlayerEmbeds() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://school.example.com/lecture-1")
        http.register(page, text: try Fixture.text("page_jw.html"))
        http.register(testURL("https://cdn.jwplayer.com/v2/media/Ab12Cd34"), body: try Fixture.data("jw_media.json"), mimeType: "application/json")
        http.register(testURL("https://cdn.jwplayer.com/manifests/Ab12Cd34.m3u8"), body: try Fixture.data("media_fmp4_live.m3u8"))

        let result = try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))

        #expect(result.extractorID == "jwplayer")
        #expect(result.title == "Lecture 1: Introduction")
        #expect(result.pageURL == page)
        #expect(result.thumbnailURL?.lastPathComponent == "poster.jpg")
        #expect(result.subtitles.map(\.language) == ["en"])

        let files = result.variants.filter { if case .http = $0.source { true } else { false } }
        #expect(files.count == 3)
        let hd = try #require(files.first { $0.height == 720 })
        #expect(hd.bitrate == 2_200_000)
        #expect(hd.estimatedSize == 55_000_000)
        #expect(files.contains { $0.isAudioOnly && $0.format == .m4a })
        // The live HLS manifest is kept but flagged.
        #expect(result.variants.contains { $0.isLive })
    }

    @Test func pipelineFollowsIframes() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://blog.example.com/post")
        http.register(page, text: try Fixture.text("page_iframe.html"))
        http.register(testURL("https://player.example.net/embed/42"), text: try Fixture.text("embed_42.html"))

        let result = try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))
        #expect(result.title == "Embedded Talk")
        #expect(result.pageURL == page)
        #expect(result.variants.first?.source == .http(testURL("https://player.example.net/files/42.mp4")))
        #expect(result.variants.first?.headers["Referer"] == "https://player.example.net/embed/42")
    }

    @Test func pageWhoseURLLooksLikeAFileIsScanned() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://commons.example.org/wiki/File:Festival_Ogoh_Ogoh_Bali.webm")
        http.register(page, text: """
        <html><head><meta property="og:title" content="Festival Ogoh Ogoh Bali"></head><body>
        <video poster="/thumb.jpg">
          <source src="//upload.example.org/transcoded/a/ab/Festival.webm.720p.vp9.webm" type='video/webm; codecs="vp9, opus"' data-transcodekey="720p.vp9.webm" data-width="1280" data-height="720">
          <source src="//upload.example.org/transcoded/a/ab/Festival.webm.360p.webm" type='video/webm; codecs="vp8, vorbis"' data-transcodekey="360p.webm" data-width="640" data-height="360">
        </video></body></html>
        """)

        let result = try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))

        #expect(result.extractorID == "generic")
        #expect(result.title == "Festival Ogoh Ogoh Bali")
        let best = try #require(result.variants.max { ($0.height ?? 0) < ($1.height ?? 0) })
        #expect(best.height == 720 && best.width == 1280)
        #expect(best.format == .webm)
        #expect(best.source == .http(testURL("https://upload.example.org/transcoded/a/ab/Festival.webm.720p.vp9.webm")))
    }

    @Test func wikimediaFilePagesUseTheVideoInfoAPI() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://commons.wikimedia.org/wiki/File:Festival_Ogoh_Ogoh_Bali.webm")
        #expect(ExtractorRegistry.standard.extractorType(for: page)?.id == "wikimedia")
        #expect(ExtractorRegistry.standard.extractorType(for: testURL("https://commons.wikimedia.org/wiki/Main_Page")) == nil)

        let api = testURL("https://commons.wikimedia.org/w/api.php?action=query&format=json&formatversion=2&titles=File:Festival_Ogoh_Ogoh_Bali.webm&prop=videoinfo&viprop=url%7Csize%7Cmime%7Cderivatives&viurlwidth=640")
        http.register(api, body: try Fixture.data("wikimedia_videoinfo.json"), mimeType: "application/json")

        let result = try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))
        #expect(result.extractorID == "wikimedia")
        #expect(result.title == "Festival Ogoh Ogoh Bali")
        #expect(result.variants.count == 3)

        let original = try #require(result.variants.first { $0.id == "wikimedia-original" })
        #expect(original.width == 640 && original.height == 368)
        #expect(original.source == .http(testURL("https://upload.wikimedia.org/wikipedia/commons/e/ea/Festival_Ogoh_Ogoh_Bali.webm")))

        // The original is the sharpest rendition, so it's selected.
        guard case .selected(let media) = QualitySelector(preferences: SelectionPreferences()).select(from: result) else {
            Issue.record("Expected a selection")
            return
        }
        #expect(media.primary.id == "wikimedia-original")
    }

    @Test(arguments: [
        ("File:Talk.webm - Wikimedia Commons", "commons.wikimedia.org", "File:Talk.webm"),
        ("Great Talk | Example", "www.example.com", "Great Talk"),
        ("Spider-Man - Official Trailer", "videos.example.com", "Spider-Man - Official Trailer")
    ])
    func stripsSiteNameFromTitles(title: String, host: String, expected: String) {
        #expect(HTMLScanner.removingSiteSuffix(from: title, host: host) == expected)
    }

    @Test func stripsDeclaredSiteName() {
        let title = HTMLScanner.removingSiteSuffix(
            from: "Three Feet in Heaven : Free Download, Borrow, and Streaming : Internet Archive",
            host: "archive.org",
            siteName: "Internet Archive"
        )
        #expect(title == "Three Feet in Heaven : Free Download, Borrow, and Streaming")
    }

    @Test func pipelineSniffsMediaContentType() async throws {
        let http = MockHTTPClient()
        let url = testURL("https://files.example.com/download?id=7")
        http.register(url, body: Data(repeating: 1, count: 1024), mimeType: "video/mp4")

        let result = try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: url))
        #expect(result.extractorID == "direct")
        #expect(result.variants.first?.format == .mp4)
    }

    @Test func scriptRenderedPagesAskForTheBrowser() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://student.example.com/courses/6/sections/32/modules/3")
        http.register(page, text: """
        <!doctype html><html><head><title>Student</title>
        <script type="module" crossorigin src="/assets/index-abc.js"></script></head>
        <body><div id="root"></div></body></html>
        """)

        await #expect(throws: ScoopyError.needsBrowser) {
            try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))
        }
    }

    @Test func pipelineReportsPagesWithoutMedia() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://www.example.com/about")
        http.register(page, text: "<html><title>About</title><p>Nothing here</p></html>")

        await #expect(throws: ScoopyError.noMediaFound) {
            try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))
        }
    }

    // MARK: - Intake

    @Test func findsLinksInFreeText() {
        let links = LinkIntake.links(in: "watch https://example.com/a and <example.org/video?id=2>, also https://example.com/a again")
        #expect(links.map(\.url.absoluteString) == ["https://example.com/a", "https://example.org/video?id=2"])
    }

    @Test func roundTripsSchemeURLs() throws {
        let link = IncomingLink(
            url: testURL("https://example.com/v?id=1&t=2"),
            referer: testURL("https://example.com/"),
            cookies: "a=1; b=2",
            postProcessing: .audioOnly
        )
        let schemeURL = try #require(LinkIntake.schemeURL(for: link))
        #expect(schemeURL.scheme == "scoopy")
        #expect(LinkIntake.link(fromSchemeURL: schemeURL) == link)
        #expect(LinkIntake.links(in: schemeURL.absoluteString) == [link])
    }

    @Test func ignoresNonLinks() {
        #expect(LinkIntake.links(in: "hello world, nothing to see").isEmpty)
        #expect(LinkIntake.link(fromSchemeURL: testURL("scoopy://add?url=javascript:alert(1)")) == nil)
    }
}
