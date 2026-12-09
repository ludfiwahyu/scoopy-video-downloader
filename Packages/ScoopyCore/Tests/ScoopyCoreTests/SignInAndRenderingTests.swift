import Foundation
import Testing
@testable import ScoopyCore

/// Pretends to be the invisible browser.
private struct FakeRenderer: PageRenderer {
    let page: @Sendable (URL) -> RenderedPage

    func render(_ url: URL, referer: URL?) async throws -> RenderedPage {
        page(url)
    }
}

private struct RecordingBackend: ExternalExtractionBackend {
    func prefers(_ url: URL) -> Bool { url.host()?.contains("youtube") ?? false }

    func extract(_ request: ExtractionRequest) async throws -> ExtractionResult {
        let variant = MediaVariant(id: "v", source: .external(ExternalMedia(pageURL: request.url, formatSelector: "best")), format: .mp4, height: 1080)
        return ExtractionResult(title: "Original", pageURL: request.url, variants: [variant], extractorID: "fake")
    }
}

@Suite("Sign-in walls and rendered pages")
struct SignInAndRenderingTests {
    private let shell = """
    <!doctype html><html><head><title>App</title><script type="module" src="/assets/app.js"></script></head>
    <body><div id="root"></div></body></html>
    """

    @Test(arguments: [
        ("https://example.com/login", true),
        ("https://example.com/users/sign_in", true),
        ("https://accounts.example.com/o/oauth2/auth", true),
        ("https://example.com/auth/callback", true),
        ("https://example.com/courses/6/modules/3", false),
        ("https://example.com/blog/how-to-login-faster", false),
        ("https://example.com/authors/jane", false)
    ])
    func recognisesSignInPages(url: String, isSignIn: Bool) {
        #expect(SignInDetector.isSignInURL(testURL(url)) == isSignIn)
    }

    @Test func renderedWebAppWithEmbedIsDownloadable() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://app.example.com/lessons/1")
        http.register(page, text: shell)
        let renderer = FakeRenderer { url in
            RenderedPage(finalURL: url, title: "Lesson 1", mediaURLs: [],
                         embedURLs: [testURL("https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ")], requiresSignIn: false)
        }

        let result = try await ExtractionPipeline(http: http, externalBackend: { RecordingBackend() }, pageRenderer: renderer)
            .extract(ExtractionRequest(url: page))
        #expect(result.pageURL == testURL("https://www.youtube.com/watch?v=aqz-KE-bpKQ"))
    }

    @Test func renderedWebAppWithStreamUsesTheSessionCookies() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://app.example.com/watch/7")
        let manifest = testURL("https://media.example.com/7/master.m3u8")
        http.register(page, text: shell)
        http.register(manifest, body: try Fixture.data("master.m3u8"), mimeType: "application/vnd.apple.mpegurl")
        let renderer = FakeRenderer { url in
            RenderedPage(finalURL: url, title: "Episode 7", mediaURLs: [manifest], embedURLs: [],
                         requiresSignIn: false, cookiesByHost: ["example.com": "session=abc"])
        }

        let result = try await ExtractionPipeline(http: http, pageRenderer: renderer).extract(ExtractionRequest(url: page))
        #expect(result.title == "Episode 7")
        #expect(result.extractorID == "rendered")
        #expect(http.requests(to: manifest).first?.value(forHTTPHeaderField: "Cookie") == "session=abc")
    }

    @Test func renderedPageAskingForAPasswordIsASignInWall() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://app.example.com/lessons/2")
        http.register(page, text: shell)
        let renderer = FakeRenderer { _ in
            RenderedPage(finalURL: testURL("https://app.example.com/login"), title: "Sign in", mediaURLs: [], embedURLs: [], requiresSignIn: true)
        }
        await #expect(throws: ScoopyError.loginRequired) {
            try await ExtractionPipeline(http: http, pageRenderer: renderer).extract(ExtractionRequest(url: page))
        }
    }

    @Test func publicWebAppWithoutVideoIsNotASignInWall() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://app.example.com/dashboard")
        http.register(page, text: shell)
        let renderer = FakeRenderer { url in
            RenderedPage(finalURL: url, title: "Dashboard", mediaURLs: [], embedURLs: [], requiresSignIn: false)
        }
        await #expect(throws: ScoopyError.noMediaFound) {
            try await ExtractionPipeline(http: http, pageRenderer: renderer).extract(ExtractionRequest(url: page))
        }
    }

    @Test func staticSignInFormIsASignInWall() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://members.example.com/videos/9")
        http.register(page, text: #"<html><body><form><input name="email"><input type="password" name="pw"></form></body></html>"#)
        await #expect(throws: ScoopyError.loginRequired) {
            try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))
        }
    }

    @Test func unauthorizedResponseIsASignInWall() async throws {
        let http = MockHTTPClient()
        let page = testURL("https://members.example.com/videos/10")
        http.register(page, body: Data(), status: 401)
        await #expect(throws: ScoopyError.loginRequired) {
            try await ExtractionPipeline(http: http).extract(ExtractionRequest(url: page))
        }
    }
}
