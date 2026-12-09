import Foundation

/// What a page showed after a real browser engine ran its scripts.
public struct RenderedPage: Sendable {
    public let finalURL: URL
    public let title: String
    /// Media files and stream manifests the page requested or put in `<video>` elements.
    public let mediaURLs: [URL]
    /// Embedded players (YouTube, Vimeo, …) the page contained.
    public let embedURLs: [URL]
    /// The page asked for a password or ended up on a sign-in page.
    public let requiresSignIn: Bool
    /// `Cookie` header values by host, from the browser session that rendered the page.
    public let cookiesByHost: [String: String]

    public init(
        finalURL: URL,
        title: String,
        mediaURLs: [URL],
        embedURLs: [URL],
        requiresSignIn: Bool,
        cookiesByHost: [String: String] = [:]
    ) {
        self.finalURL = finalURL
        self.title = title
        self.mediaURLs = mediaURLs
        self.embedURLs = embedURLs
        self.requiresSignIn = requiresSignIn
        self.cookiesByHost = cookiesByHost
    }

    func cookies(for url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        return cookiesByHost.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value
    }
}

/// Loads a page in an invisible browser, so pages built by JavaScript (web apps, course
/// platforms) can be inspected. It shares the Guided Browser's session: once someone signs in
/// there, rendered pages see what they're allowed to see.
public protocol PageRenderer: Sendable {
    func render(_ url: URL, referer: URL?) async throws -> RenderedPage
}

/// Recognises sign-in walls in a site-independent way.
public enum SignInDetector {
    /// URLs of sign-in pages: `/login`, `/signin`, `/auth/…`, `accounts.example.com`, SSO…
    public static func isSignInURL(_ url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        if ["login.", "signin.", "accounts.", "auth.", "sso.", "id.", "identity."].contains(where: host.hasPrefix) {
            return true
        }
        let path = url.path().lowercased()
        let pattern = #"(^|/)(log-?in|sign-?in|auth(enticate)?|sso|oauth2?|session/new|users?/sign_in|account/login)(/|$|\.)"#
        return path.range(of: pattern, options: .regularExpression) != nil
    }

    /// A visible password field means the page is asking someone to sign in.
    public static func hasPasswordField(_ html: String) -> Bool {
        html.range(of: #"<input[^>]+type\s*=\s*["']?password"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
