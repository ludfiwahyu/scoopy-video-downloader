import Foundation
import Observation
import ScoopyCore
import WebKit

/// Progress of looking up the original video behind a captured embed.
enum OriginalLookup {
    case searching
    case found(ExtractionResult)
    case failed(String)
}

/// A media URL captured while browsing.
struct CapturedMedia: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let format: MediaFormat
    /// An embedded player page (YouTube, Vimeo, …) rather than a media file.
    var isEmbed = false
    let pageURL: URL?
    let pageTitle: String
    let capturedAt = Date.now

    var displayName: String {
        if isEmbed, !pageTitle.isEmpty { return pageTitle }
        return url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
    }

    var kindLabel: String {
        if isEmbed {
            let host = (url.host() ?? "").lowercased()
            let names = ["youtube": "YouTube", "vimeo": "Vimeo", "mediadelivery": "Bunny", "wistia": "Wistia",
                         "cloudflarestream": "Cloudflare", "videodelivery": "Cloudflare", "dailymotion": "Dailymotion",
                         "twitch": "Twitch", "jwp": "JW Player", "loom": "Loom", "streamable": "Streamable"]
            return names.first { host.contains($0.key) }?.value ?? String(localized: "Player")
        }
        return switch format {
        case .hls: "HLS"
        case .dash: "DASH"
        default: format.rawValue.uppercased()
        }
    }
}

/// Drives the Guided Browser: a web page plus the list of media it has loaded.
@MainActor
@Observable
final class GuidedBrowserModel {
    /// Created on first use: making a WebKit page while SwiftUI is still building the app's
    /// scenes deadlocks launch, and many sessions never open the browser.
    var page: WebPage {
        if let existingPage { return existingPage }
        let page = Self.makePage(sink: sink)
        existingPage = page
        return page
    }
    @ObservationIgnored private var existingPage: WebPage?
    private(set) var captured: [CapturedMedia] = []
    /// Original videos found for captured embeds, by capture ID.
    private(set) var originals: [CapturedMedia.ID: OriginalLookup] = [:]
    var address = ""

    /// Looks up a link's media; provided by the downloads model.
    @ObservationIgnored var analyze: ((IncomingLink) async throws -> ExtractionResult)?

    @ObservationIgnored private let sink = CaptureSink()

    private static func makePage(sink: CaptureSink) -> WebPage {
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.addUserScript(WKUserScript(
            source: MediaCaptureScript.source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        configuration.userContentController.add(CaptureMessageHandler(sink: sink), name: MediaCaptureScript.messageHandlerName)
        return WebPage(configuration: configuration, navigationDecider: MediaNavigationDecider(sink: sink))
    }

    init() {
        sink.onCapture = { [weak self] url, contentType, pageURL, title in
            self?.capture(url: url, contentType: contentType, pageURL: pageURL, title: title)
        }
    }

    // MARK: - Navigation

    func loadAddress() {
        guard let url = LinkIntake.links(in: address).first?.url
            ?? URL(string: "https://duckduckgo.com/?q=\(address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") else { return }
        page.load(URLRequest(url: url))
    }

    func load(_ url: URL) {
        address = url.absoluteString
        page.load(URLRequest(url: url))
    }

    func syncAddress() {
        if let url = page.url {
            address = url.absoluteString
        }
    }

    func clearCaptured() {
        captured.removeAll()
        originals.removeAll()
    }

    /// Finds the original video behind an embed in the background, so its real title and
    /// qualities show before anything downloads.
    private func findOriginal(of media: CapturedMedia) {
        guard let analyze else { return }
        originals[media.id] = .searching
        Task {
            let link = await link(for: media)
            do {
                originals[media.id] = .found(try await analyze(link))
            } catch {
                originals[media.id] = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    // MARK: - Capture

    private func capture(url: URL, contentType: String?, pageURL: URL?, title: String) {
        if contentType == "scoopy/embed" {
            guard !captured.contains(where: { $0.url == url }) else { return }
            var media = CapturedMedia(url: url, format: .unknown, pageURL: pageURL ?? page.url, pageTitle: title)
            media.isEmbed = true
            captured.insert(media, at: 0)
            findOriginal(of: media)
            return
        }
        let format = contentType.flatMap(MediaFormat.init(mimeType:)) ?? MediaFormat(url: url)
        guard let format, format.kind == .video || format.kind == .audio else { return }
        guard !isSegment(url), !captured.contains(where: { $0.url == url }) else { return }
        captured.insert(CapturedMedia(url: url, format: format, pageURL: pageURL ?? page.url, pageTitle: title), at: 0)
    }

    /// Stream pieces are noise; only whole files and manifests are offered.
    private func isSegment(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if ["ts", "m4s", "cmfv", "cmfa"].contains(url.pathExtension.lowercased()) { return true }
        return name.range(of: #"^(seg|segment|chunk|frag|fragment|part)[-_]?\d+"#, options: .regularExpression) != nil
    }

    /// Link for the download list, carrying the page as referer and its cookies.
    func link(for media: CapturedMedia) async -> IncomingLink {
        let cookies = await cookieHeader(for: media.url)
        return IncomingLink(url: media.url, referer: media.pageURL, cookies: cookies)
    }

    /// Link for the current page itself, letting the extractors take a look.
    func linkForCurrentPage() async -> IncomingLink? {
        guard let url = page.url else { return nil }
        return IncomingLink(url: url, cookies: await cookieHeader(for: url))
    }

    private func cookieHeader(for url: URL) async -> String? {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard let host = url.host() else { return nil }
        let matching = cookies.filter { cookie in
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return host == domain || host.hasSuffix("." + domain)
        }
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}

// MARK: - WebKit bridges

/// Shared callback target, so the WebKit delegates can be created before the model finishes initializing.
@MainActor
private final class CaptureSink {
    var onCapture: ((URL, String?, URL?, String) -> Void)?
}

/// Receives messages posted by `MediaCaptureScript`.
private final class CaptureMessageHandler: NSObject, WKScriptMessageHandler {
    private let sink: CaptureSink

    init(sink: CaptureSink) {
        self.sink = sink
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let urlString = body["url"] as? String,
              let url = URL(string: urlString) else { return }
        let contentType = (body["contentType"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let pageURL = (body["page"] as? String).flatMap(URL.init(string:))
        let title = body["title"] as? String ?? ""
        MainActor.assumeIsolated {
            sink.onCapture?(url, contentType, pageURL, title)
        }
    }
}

/// Catches navigations that would open a media file directly and lists them instead.
private struct MediaNavigationDecider: WebPage.NavigationDeciding {
    let sink: CaptureSink

    mutating func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy {
        let urlResponse = response.response
        if let mime = urlResponse.mimeType,
           let format = MediaFormat(mimeType: mime),
           format.kind == .video || format.kind == .audio,
           let url = urlResponse.url {
            sink.onCapture?(url, mime, nil, "")
            return .cancel
        }
        return .allow
    }
}
