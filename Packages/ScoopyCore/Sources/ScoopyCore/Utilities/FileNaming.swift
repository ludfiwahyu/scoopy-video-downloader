import Foundation

/// Builds safe, unique file names for downloaded media.
public enum FileNaming {
    /// Removes characters Finder doesn't allow and trims the name to a sane length.
    public static func sanitized(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = title
            .components(separatedBy: forbidden)
            .joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let limited = String(cleaned.prefix(180))
        return limited.isEmpty ? String(localized: "Untitled") : limited
    }

    /// Returns a URL in `directory` that doesn't exist yet, adding " 2", " 3", … if needed.
    public static func uniqueURL(
        in directory: URL,
        name: String,
        pathExtension: String,
        fileManager: FileManager = .default
    ) -> URL {
        let base = sanitized(name)
        var candidate = directory.appending(path: base).appendingPathExtension(pathExtension)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = directory.appending(path: "\(base) \(counter)").appendingPathExtension(pathExtension)
            counter += 1
        }
        return candidate
    }
}
