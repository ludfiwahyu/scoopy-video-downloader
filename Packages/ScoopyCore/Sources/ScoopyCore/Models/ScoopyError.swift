import Foundation

/// Errors surfaced to the user. Messages are localized through the app's string catalog.
public enum ScoopyError: Error, Equatable, Sendable, LocalizedError {
    case invalidURL(String)
    case noMediaFound
    /// The page is a web app that only loads its video in a browser (often after signing in).
    case needsBrowser
    case unsupportedContent(String)
    case drmProtected
    case liveStreamNotSupported
    case httpStatus(Int)
    case malformedManifest(String)
    case decryptionFailed
    case postProcessingFailed(String)
    case ffmpegUnavailable
    case fileSystem(String)
    case cancelled
    case loginRequired
    case geoBlocked
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let value):
            String(localized: "“\(value)” isn’t a valid link.")
        case .noMediaFound:
            String(localized: "No downloadable video was found on this page.")
        case .needsBrowser:
            String(localized: "This page builds its content with scripts, and no video was found in it.")
        case .unsupportedContent(let type):
            String(localized: "This kind of content isn’t supported (\(type)).")
        case .drmProtected:
            String(localized: "This media is protected by DRM and can’t be downloaded.")
        case .liveStreamNotSupported:
            String(localized: "Live streams aren’t supported yet.")
        case .httpStatus(let code):
            String(localized: "The server responded with error \(code).")
        case .malformedManifest(let detail):
            String(localized: "The stream manifest couldn’t be read (\(detail)).")
        case .decryptionFailed:
            String(localized: "A stream segment couldn’t be decrypted.")
        case .postProcessingFailed(let detail):
            String(localized: "Post-processing failed: \(detail)")
        case .ffmpegUnavailable:
            String(localized: "FFmpeg isn’t available. Install it with Homebrew or choose its location in Settings.")
        case .fileSystem(let detail):
            String(localized: "The file couldn’t be saved: \(detail)")
        case .cancelled:
            String(localized: "The download was cancelled.")
        case .loginRequired:
            String(localized: "This video is behind a sign-in. Open it in the Guided Browser and sign in once; Scoopy remembers the session for next time.")
        case .geoBlocked:
            String(localized: "This video isn’t available in your country.")
        case .unavailable(let reason):
            String(localized: "This video isn’t available: \(reason)")
        }
    }

    /// Whether retrying the same request might succeed.
    public var isTransient: Bool {
        if case .httpStatus(let code) = self {
            // Video CDNs sometimes refuse a freshly issued stream URL; fetching a new one helps.
            return code == 403 || code == 408 || code == 429 || (500...599).contains(code)
        }
        return false
    }
}
