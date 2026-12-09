import Foundation
import ScoopyCore
import WebKit

/// Renders pages in an invisible WebKit browser for the extraction pipeline.
///
/// It uses the same website data store as the Guided Browser, so after someone signs in to a
/// site there once, links from that site can be downloaded directly.
final class HeadlessPageRenderer: PageRenderer {
    /// How long to wait for a page and its scripts before inspecting it.
    private let loadTimeout: Duration = .seconds(15)
    private let settleTime: Duration = .seconds(3)

    func render(_ url: URL, referer: URL?) async throws -> RenderedPage {
        try await Self.render(url, referer: referer, loadTimeout: loadTimeout, settleTime: settleTime)
    }

    @MainActor
    private static func render(_ url: URL, referer: URL?, loadTimeout: Duration, settleTime: Duration) async throws -> RenderedPage {
        let collector = RenderCollector()
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.addUserScript(WKUserScript(
            source: MediaCaptureScript.source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        configuration.userContentController.add(collector, name: MediaCaptureScript.messageHandlerName)
        defer { configuration.userContentController.removeScriptMessageHandler(forName: MediaCaptureScript.messageHandlerName) }

        let page = WebPage(configuration: configuration)
        var request = URLRequest(url: url)
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        }

        // Load, but never wait forever on pages that keep connections open.
        var finished = false
        let loading = Task { @MainActor in
            for try await event in page.load(request) where event == .finished {
                finished = true
                break
            }
        }
        let clock = ContinuousClock()
        let deadline = clock.now + loadTimeout
        while !finished, clock.now < deadline, !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(250))
        }
        loading.cancel()
        try Task.checkCancellation()

        // Web apps fetch their data after the page loads; many players only request their
        // stream once playback starts, so nudge muted playback.
        try await Task.sleep(for: settleTime)
        _ = try? await page.callJavaScript(Self.startPlayback)
        try await Task.sleep(for: settleTime)

        let info = (try? await page.callJavaScript(Self.inspect)) as? [String: Any] ?? [:]
        let finalURL = page.url ?? url
        let frames = (info["frames"] as? [String] ?? []).compactMap(URL.init(string:))
        let videos = (info["videos"] as? [String] ?? []).compactMap(URL.init(string:))

        let embeds = unique(collector.embeds + frames.filter(EmbedResolver.isEmbed))
        let media = unique(collector.media + videos.filter { MediaFormat(url: $0) != nil })
        let hasPasswordField = info["hasPasswordField"] as? Bool ?? false
        let requiresSignIn = (hasPasswordField || SignInDetector.isSignInURL(finalURL)) && embeds.isEmpty && media.isEmpty

        return RenderedPage(
            finalURL: finalURL,
            title: info["title"] as? String ?? page.title,
            mediaURLs: media,
            embedURLs: embeds,
            requiresSignIn: requiresSignIn,
            cookiesByHost: await cookiesByHost()
        )
    }

    // MARK: - Scripts

    private static let startPlayback = """
    document.querySelectorAll("video, audio").forEach(element => {
      element.muted = true;
      const playing = element.play();
      if (playing && playing.catch) { playing.catch(() => {}); }
    });
    return true;
    """

    private static let inspect = """
    const visible = element => !!(element.offsetWidth || element.offsetHeight || element.getClientRects().length);
    return {
      title: document.title,
      hasPasswordField: Array.from(document.querySelectorAll("input[type=password]")).some(visible),
      frames: Array.from(document.querySelectorAll("iframe")).map(f => f.src).filter(Boolean),
      videos: Array.from(document.querySelectorAll("video, audio, source"))
        .map(e => e.currentSrc || e.src).filter(src => src && !src.startsWith("blob:"))
    };
    """

    // MARK: - Helpers

    @MainActor
    private static func cookiesByHost() async -> [String: String] {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        var grouped: [String: [String]] = [:]
        for cookie in cookies {
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            grouped[domain.lowercased(), default: []].append("\(cookie.name)=\(cookie.value)")
        }
        return grouped.mapValues { $0.joined(separator: "; ") }
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }
}

/// Collects what `MediaCaptureScript` reports while a page renders.
@MainActor
private final class RenderCollector: NSObject, WKScriptMessageHandler {
    private(set) var media: [URL] = []
    private(set) var embeds: [URL] = []

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // WebKit delivers script messages on the main thread.
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any],
                  let urlString = body["url"] as? String,
                  let url = URL(string: urlString) else { return }
            let contentType = body["contentType"] as? String
            if contentType == "scoopy/embed" {
                embeds.append(url)
            } else if !HTMLScanner.isLikelySegment(url) {
                media.append(url)
            }
        }
    }
}
