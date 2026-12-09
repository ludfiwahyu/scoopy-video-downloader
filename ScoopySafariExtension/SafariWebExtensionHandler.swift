import AppKit
import SafariServices

/// Receives messages from the extension's background script and forwards links to the app
/// through the `scoopy://` URL scheme.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]

        var succeeded = false
        if message["action"] as? String == "add",
           let urlString = message["url"] as? String,
           let schemeURL = Self.schemeURL(
               url: urlString,
               referer: message["referer"] as? String,
               cookies: message["cookies"] as? String,
               postProcessing: message["postprocessing"] as? String
           ) {
            succeeded = NSWorkspace.shared.open(schemeURL)
        }

        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: ["ok": succeeded]]
        context.completeRequest(returningItems: [response])
    }

    /// Mirrors `LinkIntake.schemeURL(for:)` in ScoopyCore.
    static func schemeURL(url: String, referer: String?, cookies: String?, postProcessing: String?) -> URL? {
        guard let target = URL(string: url), target.scheme == "http" || target.scheme == "https" else { return nil }
        var components = URLComponents()
        components.scheme = "scoopy"
        components.host = "add"
        var items = [URLQueryItem(name: "url", value: target.absoluteString)]
        if let referer, !referer.isEmpty { items.append(URLQueryItem(name: "referer", value: referer)) }
        if let cookies, !cookies.isEmpty { items.append(URLQueryItem(name: "cookies", value: cookies)) }
        if let postProcessing, !postProcessing.isEmpty { items.append(URLQueryItem(name: "postprocessing", value: postProcessing)) }
        components.queryItems = items
        return components.url
    }
}
