import Foundation

/// Maps yt-dlp's error output to `ScoopyError`, so people see what went wrong in plain words.
enum YtDlpErrorClassifier {
    static func classify(_ message: String) -> ScoopyError {
        let text = message.lowercased()

        if let code = httpStatus(in: text) {
            return .httpStatus(code)
        }
        if text.contains("drm") {
            return .drmProtected
        }
        if text.contains("unsupported url") {
            return .noMediaFound
        }
        if text.contains("in your country") || text.contains("geo restrict") || text.contains("geo-restrict") {
            return .geoBlocked
        }
        if text.contains("private video") || text.contains("sign in") || text.contains("login required")
            || text.contains("members-only") || text.contains("use --cookies") || text.contains("authentication") {
            return .loginRequired
        }
        if text.contains("is live") || text.contains("live event will begin") || text.contains("premieres in") {
            return .liveStreamNotSupported
        }
        if text.contains("requested format is not available") {
            return .unavailable(String(localized: "the chosen quality is no longer offered"))
        }
        if text.contains("video unavailable") || text.contains("has been removed") || text.contains("not available") {
            return .unavailable(firstLine(of: message))
        }
        if text.contains("no space left") {
            return .fileSystem(String(localized: "The disk is full."))
        }
        if text.contains("timed out") || text.contains("connection reset") || text.contains("temporary failure in name resolution")
            || text.contains("network is unreachable") || text.contains("nodename nor servname") {
            return .httpStatus(408)
        }
        return .unsupportedContent(firstLine(of: message))
    }

    private static func httpStatus(in text: String) -> Int? {
        guard let range = text.range(of: #"http error (\d{3})"#, options: .regularExpression) else { return nil }
        return Int(text[range].suffix(3))
    }

    private static func firstLine(of message: String) -> String {
        message.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? message
    }
}
