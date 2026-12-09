import Foundation

/// Small wrapper around `NSRegularExpression` for the scanning extractors do.
enum TextPatterns {
    /// Returns every match of `pattern`, as a map from capture-group name to value.
    static func matches(
        of pattern: String,
        in text: String,
        options: NSRegularExpression.Options = [.caseInsensitive]
    ) -> [[String: String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            assertionFailure("Invalid pattern: \(pattern)")
            return []
        }
        let names = captureGroupNames(in: pattern)
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { match in
            var values: [String: String] = [:]
            for name in names {
                let groupRange = match.range(withName: name)
                if groupRange.location != NSNotFound, let swiftRange = Range(groupRange, in: text) {
                    values[name] = String(text[swiftRange])
                }
            }
            return values
        }
    }

    /// Returns the values of one named group across all matches.
    static func values(
        of group: String,
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = [.caseInsensitive]
    ) -> [String] {
        matches(of: pattern, in: text, options: options).compactMap { $0[group] }
    }

    /// First value of one named group, if any.
    static func firstValue(
        of group: String,
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = [.caseInsensitive]
    ) -> String? {
        values(of: group, pattern: pattern, in: text, options: options).first
    }

    private static func captureGroupNames(in pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\(\?<([A-Za-z][A-Za-z0-9]*)>"#) else { return [] }
        let range = NSRange(pattern.startIndex..., in: pattern)
        return regex.matches(in: pattern, range: range).compactMap { match in
            Range(match.range(at: 1), in: pattern).map { String(pattern[$0]) }
        }
    }
}

extension String {
    /// Decodes the handful of HTML entities that show up in attribute values.
    var decodingHTMLEntities: String {
        var result = self
        let entities = [
            "&amp;": "&", "&quot;": "\"", "&#34;": "\"", "&#39;": "'", "&apos;": "'",
            "&lt;": "<", "&gt;": ">", "&#x2F;": "/", "&#47;": "/", "&nbsp;": " "
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }

    /// Undoes JSON string escaping of slashes and unicode ampersands (`\/`, `&`).
    var unescapingJSONSlashes: String {
        replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u0026", with: "&")
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/")
    }

    /// Trimmed, non-empty version of the string.
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension URL {
    /// Resolves a possibly relative or protocol-relative reference against this URL.
    func resolving(_ reference: String) -> URL? {
        let cleaned = reference.trimmingCharacters(in: .whitespacesAndNewlines).decodingHTMLEntities
        guard !cleaned.isEmpty, !cleaned.hasPrefix("data:"), !cleaned.hasPrefix("blob:") else { return nil }
        if cleaned.hasPrefix("//") {
            return URL(string: "\(scheme ?? "https"):\(cleaned)")
        }
        return URL(string: cleaned, relativeTo: self)?.absoluteURL
            ?? cleaned.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                .flatMap { URL(string: $0, relativeTo: self)?.absoluteURL }
    }
}
