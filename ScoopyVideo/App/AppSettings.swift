import Foundation
import ScoopyCore

/// `UserDefaults` keys, shared by `@AppStorage` in Settings and the download model.
enum SettingsKey {
    static let qualityPreference = "qualityPreference"
    static let customMaxWidth = "customMaxWidth"
    static let customMaxHeight = "customMaxHeight"
    static let preferMP4 = "preferMP4"
    static let forceMP4 = "forceMP4"
    static let postProcessing = "postProcessing"
    static let audioFormat = "audioFormat"
    static let preferredLanguages = "preferredLanguages"
    static let downloadSubtitles = "downloadSubtitles"
    static let maxConcurrentDownloads = "maxConcurrentDownloads"
    static let delayBetweenDownloads = "delayBetweenDownloads"
    static let startAutomatically = "startAutomatically"
    static let notifyOnCompletion = "notifyOnCompletion"
    static let destinationBookmark = "destinationBookmark"
    static let customFFmpegPath = "customFFmpegPath"
    static let watchClipboard = "watchClipboard"
    static let useYtDlp = "useYtDlp"
    static let customYtDlpPath = "customYtDlpPath"
}

/// Typed access to user preferences.
enum AppSettings {
    private static var defaults: UserDefaults { .standard }

    static func registerDefaults() {
        defaults.register(defaults: [
            SettingsKey.qualityPreference: QualityPreference.best.rawValue,
            SettingsKey.customMaxWidth: 1920,
            SettingsKey.customMaxHeight: 1080,
            SettingsKey.preferMP4: true,
            SettingsKey.forceMP4: false,
            SettingsKey.postProcessing: PostProcessingOption.none.rawValue,
            SettingsKey.audioFormat: AudioFormatPreference.m4a.rawValue,
            SettingsKey.preferredLanguages: "",
            SettingsKey.downloadSubtitles: false,
            SettingsKey.maxConcurrentDownloads: 3,
            SettingsKey.delayBetweenDownloads: 0,
            SettingsKey.startAutomatically: true,
            SettingsKey.notifyOnCompletion: true,
            SettingsKey.watchClipboard: true,
            SettingsKey.useYtDlp: true
        ])
    }

    // MARK: - Selection

    static func selectionPreferences(postProcessingOverride: PostProcessingOption? = nil) -> SelectionPreferences {
        SelectionPreferences(
            quality: QualityPreference(rawValue: defaults.string(forKey: SettingsKey.qualityPreference) ?? "") ?? .best,
            customMaxWidth: defaults.integer(forKey: SettingsKey.customMaxWidth),
            customMaxHeight: defaults.integer(forKey: SettingsKey.customMaxHeight),
            preferMP4: defaults.bool(forKey: SettingsKey.preferMP4),
            forceMP4: defaults.bool(forKey: SettingsKey.forceMP4),
            postProcessing: postProcessingOverride ?? postProcessing,
            audioFormat: AudioFormatPreference(rawValue: defaults.string(forKey: SettingsKey.audioFormat) ?? "") ?? .m4a,
            preferredAudioLanguages: preferredLanguages
        )
    }

    static var postProcessing: PostProcessingOption {
        PostProcessingOption(rawValue: defaults.string(forKey: SettingsKey.postProcessing) ?? "") ?? .none
    }

    /// Comma-separated codes such as "id, en".
    static var preferredLanguages: [String] {
        (defaults.string(forKey: SettingsKey.preferredLanguages) ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static var downloadSubtitles: Bool { defaults.bool(forKey: SettingsKey.downloadSubtitles) }
    static var startAutomatically: Bool { defaults.bool(forKey: SettingsKey.startAutomatically) }
    static var notifyOnCompletion: Bool { defaults.bool(forKey: SettingsKey.notifyOnCompletion) }
    static var watchClipboard: Bool { defaults.bool(forKey: SettingsKey.watchClipboard) }
    static var maxConcurrentDownloads: Int { max(1, defaults.integer(forKey: SettingsKey.maxConcurrentDownloads)) }
    static var delayBetweenDownloads: Duration { .seconds(defaults.integer(forKey: SettingsKey.delayBetweenDownloads)) }

    /// FFmpeg lookup reads `UserDefaults` directly so it can run off the main actor.
    static func locateFFmpeg() -> FFmpegTranscoder? {
        FFmpegTranscoder.locate(customPath: UserDefaults.standard.string(forKey: SettingsKey.customFFmpegPath))
    }

    /// yt-dlp, when enabled and installed. Reads `UserDefaults` directly so it can run off the main actor.
    static func locateYtDlp() -> YtDlpBackend? {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: SettingsKey.useYtDlp) else { return nil }
        return YtDlpBackend.locate(
            customPath: defaults.string(forKey: SettingsKey.customYtDlpPath),
            ffmpegURL: locateFFmpeg()?.executableURL
        )
    }

    // MARK: - Destination folder

    /// Folder resolved from the bookmark; security-scoped access is started once and kept.
    @MainActor private static var resolvedDestination: URL?

    /// The chosen download folder, or ~/Downloads.
    @MainActor static var destinationDirectory: URL {
        if let resolvedDestination { return resolvedDestination }
        var url = URL.downloadsDirectory
        if let data = defaults.data(forKey: SettingsKey.destinationBookmark) {
            var isStale = false
            if let bookmarked = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &isStale),
               bookmarked.startAccessingSecurityScopedResource() {
                url = bookmarked
                if isStale {
                    try? storeBookmark(for: bookmarked)
                }
            }
        }
        resolvedDestination = url
        return url
    }

    @MainActor static func setDestinationDirectory(_ url: URL) throws {
        try storeBookmark(for: url)
        resolvedDestination?.stopAccessingSecurityScopedResource()
        resolvedDestination = nil
    }

    private static func storeBookmark(for url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: SettingsKey.destinationBookmark)
    }

    @MainActor static func resetDestinationDirectory() {
        defaults.removeObject(forKey: SettingsKey.destinationBookmark)
        resolvedDestination?.stopAccessingSecurityScopedResource()
        resolvedDestination = nil
    }
}
