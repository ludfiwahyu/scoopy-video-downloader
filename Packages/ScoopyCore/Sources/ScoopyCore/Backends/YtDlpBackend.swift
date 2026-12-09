import Foundation

/// Media hosted by a site that an external engine (yt-dlp) knows how to fetch.
public struct ExternalMedia: Hashable, Codable, Sendable {
    public let pageURL: URL
    /// yt-dlp format selector, e.g. `"137"` or `"137+140"` (video + audio).
    public let formatSelector: String

    public init(pageURL: URL, formatSelector: String) {
        self.pageURL = pageURL
        self.formatSelector = formatSelector
    }
}

/// Uses a local yt-dlp install to list and download formats from 1,800+ sites (YouTube, Vimeo, …).
///
/// yt-dlp talks to each site's servers and keeps up with their changes; Scoopy only parses its
/// JSON and drives downloads, so no site-specific signature or anti-bot logic lives in this app.
public struct YtDlpBackend: Sendable {
    public let executableURL: URL
    public let ffmpegURL: URL?

    public init(executableURL: URL, ffmpegURL: URL? = nil) {
        self.executableURL = executableURL
        self.ffmpegURL = ffmpegURL
    }

    /// Finds yt-dlp: a custom path, a copy bundled in the app, or a Homebrew install.
    public static func locate(customPath: String? = nil, ffmpegURL: URL? = nil) -> YtDlpBackend? {
        var candidates: [URL] = []
        if let customPath = customPath?.nonEmpty {
            candidates.append(URL(filePath: customPath))
        }
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "yt-dlp") {
            candidates.append(bundled)
        }
        candidates += ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"].map { URL(filePath: $0) }
        return candidates
            .first { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
            .map { YtDlpBackend(executableURL: $0, ffmpegURL: ffmpegURL) }
    }

    // MARK: - Site routing

    /// Sites where yt-dlp is the best first choice. Everything else tries Scoopy's own
    /// extractors first and falls back to yt-dlp only when they find nothing.
    private static let preferredHosts = [
        "youtube.com", "youtu.be", "youtube-nocookie.com", "vimeo.com", "dailymotion.com", "dai.ly",
        "x.com", "twitter.com", "instagram.com", "tiktok.com", "facebook.com", "fb.watch",
        "reddit.com", "redd.it", "twitch.tv", "soundcloud.com", "bilibili.com", "bandcamp.com",
        "streamable.com", "rumble.com", "ted.com", "threads.net", "bsky.app", "nicovideo.jp"
    ]

    public static func isPreferred(for url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return preferredHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: - Extraction

    public func extract(_ request: ExtractionRequest) async throws -> ExtractionResult {
        var arguments = commonArguments + ["--dump-single-json", "--no-playlist", "--skip-download"]
        arguments += headerArguments(for: request)
        arguments.append(request.url.absoluteString)

        let output: ProcessRunner.Output
        do {
            output = try await ProcessRunner(executableURL: executableURL).run(arguments)
        } catch let failure as ProcessRunner.ProcessFailure {
            throw YtDlpErrorClassifier.classify(failure.message)
        }
        let info = try JSONDecoder().decode(YtDlpInfo.self, from: output.stdout)
        return try Self.result(from: info, request: request)
    }

    static func result(from info: YtDlpInfo, request: ExtractionRequest) throws -> ExtractionResult {
        let pageURL = info.webpageURL.flatMap(URL.init(string:)) ?? request.url
        let formats = Self.usefulFormats(info.formats ?? [])
        let audioGroup = "ytdlp-audio"
        let hasSeparateAudio = formats.contains { !$0.hasVideo && $0.hasAudio }

        let variants: [MediaVariant] = formats.map { format in
            let videoOnly = format.hasVideo && !format.hasAudio
            return MediaVariant(
                id: "ytdlp-\(format.formatID)",
                source: .external(ExternalMedia(pageURL: pageURL, formatSelector: format.formatID)),
                format: format.mediaFormat,
                width: format.hasVideo ? format.width : nil,
                height: format.hasVideo ? format.height : nil,
                bitrate: format.tbr.map { Int($0 * 1000) },
                frameRate: format.fps,
                videoCodec: format.hasVideo ? format.vcodec : nil,
                audioCodec: format.hasAudio ? format.acodec : nil,
                language: format.language,
                label: format.formatNote,
                estimatedSize: format.filesize ?? format.filesizeApprox,
                isLive: info.isLive ?? false,
                audioGroupID: videoOnly && hasSeparateAudio ? audioGroup : nil,
                groupID: format.hasVideo ? nil : audioGroup,
                isDefault: format.formatNote?.localizedCaseInsensitiveContains("original") ?? false
                    || (format.languagePreference ?? 0) > 0,
                hasVideo: format.hasVideo,
                hasAudio: format.hasAudio
            )
        }

        guard !variants.isEmpty else { throw ScoopyError.noMediaFound }
        return ExtractionResult(
            title: info.title?.nonEmpty ?? pageURL.host() ?? String(localized: "Untitled"),
            pageURL: pageURL,
            thumbnailURL: info.thumbnail.flatMap(URL.init(string:)),
            variants: variants,
            extractorID: "yt-dlp:\(info.extractorKey ?? "generic")"
        )
    }

    /// Drops storyboards, duplicate HLS copies of progressive formats, dynamic-range-compressed
    /// audio and codecs players can't handle, so the picker stays readable.
    static func usefulFormats(_ formats: [YtDlpFormat]) -> [YtDlpFormat] {
        let playable = formats.filter { format in
            guard format.hasVideo || format.hasAudio else { return false }
            if format.protocolName == "mhtml" || format.formatNote == "storyboard" { return false }
            if format.formatID.hasSuffix("-drc") { return false }
            let codecs = [format.vcodec, format.acodec].compactMap { $0?.lowercased() }
            return !codecs.contains { $0.hasPrefix("iamf") }
        }
        // When the site offers direct HTTPS files, its HLS copies add nothing but noise.
        let hasDirect = playable.contains { $0.protocolName == "https" || $0.protocolName == "http" }
        return hasDirect ? playable.filter { !($0.protocolName?.hasPrefix("m3u8") ?? false) } : playable
    }

    // MARK: - Download

    /// Downloads `media` into `workDirectory` and returns the finished file. yt-dlp merges
    /// separate video and audio with FFmpeg and resumes from its own `.part` files.
    func download(
        _ media: ExternalMedia,
        headers: [String: String],
        workDirectory: URL,
        trackName: String,
        reporter: ProgressReporter
    ) async throws -> DownloadedTrack {
        let template = workDirectory.appending(path: "\(trackName).%(ext)s").path(percentEncoded: false)
        var arguments = commonArguments + [
            "--no-playlist",
            "--format", media.formatSelector,
            "--output", template,
            "--newline",
            "--progress-template", "download:SCOOPY %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
            "--no-mtime"
        ]
        if let ffmpegURL {
            arguments += ["--ffmpeg-location", ffmpegURL.path(percentEncoded: false)]
        }
        arguments += headerArguments(cookies: headers["Cookie"], referer: headers["Referer"])
        arguments.append(media.pageURL.absoluteString)

        // Each "+"-joined format is fetched in turn; progress is spread across them.
        let stages = max(1, media.formatSelector.split(separator: "+").count)
        await reporter.setTotal(trackName, units: Double(stages), bytes: nil)
        let tracker = StageTracker(stages: stages)

        // yt-dlp fetches fresh stream URLs on every run, so transient refusals (403/429/5xx)
        // usually succeed on the next attempt; `.part` files let it continue where it stopped.
        let runner = ProcessRunner(executableURL: executableURL)
        let finalArguments = arguments
        try await withRetry(attempts: 3) {
            do {
                _ = try await runner.stream(finalArguments) { line in
                    guard let update = tracker.update(from: line) else { return }
                    Task { await reporter.setProgress(trackName, units: update.units, bytes: update.bytes) }
                }
            } catch let failure as ProcessRunner.ProcessFailure {
                Log.download.info("yt-dlp failed: \(failure.message, privacy: .public)")
                throw YtDlpErrorClassifier.classify(failure.message)
            }
        }
        await reporter.setProgress(trackName, units: Double(stages), bytes: tracker.totalBytes)

        let files = (try? FileManager.default.contentsOfDirectory(at: workDirectory, includingPropertiesForKeys: nil)) ?? []
        guard let output = files.first(where: {
            $0.deletingPathExtension().lastPathComponent == trackName && !["part", "ytdl", "json"].contains($0.pathExtension)
        }) else {
            throw ScoopyError.fileSystem(String(localized: "yt-dlp didn’t produce a file."))
        }
        return DownloadedTrack(url: output, format: MediaFormat(url: output) ?? .mp4, isSegmented: false)
    }

    // MARK: - Arguments

    private var commonArguments: [String] {
        ["--no-cache-dir", "--no-warnings", "--no-color", "--ignore-config"]
    }

    private func headerArguments(for request: ExtractionRequest) -> [String] {
        headerArguments(cookies: request.cookies, referer: request.referer?.absoluteString)
    }

    private func headerArguments(cookies: String?, referer: String?) -> [String] {
        var arguments: [String] = []
        if let cookies, !cookies.isEmpty {
            arguments += ["--add-headers", "Cookie:\(cookies)"]
        }
        if let referer {
            arguments += ["--referer", referer]
        }
        return arguments
    }
}

// MARK: - Progress parsing

/// Turns `SCOOPY <downloaded> <total> <estimate>` lines into overall progress across stages.
final class StageTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let stages: Int
    private var stage = 0
    private var lastDownloaded: Int64 = 0
    private var completedBytes: Int64 = 0

    init(stages: Int) {
        self.stages = stages
    }

    var totalBytes: Int64 {
        lock.withLock { completedBytes + lastDownloaded }
    }

    func update(from line: String) -> (units: Double, bytes: Int64)? {
        guard line.hasPrefix("SCOOPY ") else { return nil }
        let fields = line.split(separator: " ").dropFirst().map { Double($0) }
        guard let downloaded = fields.first ?? nil else { return nil }
        let total = (fields.count > 1 ? fields[1] : nil) ?? (fields.count > 2 ? fields[2] : nil)
        return lock.withLock {
            let bytes = Int64(downloaded)
            // A drop in downloaded bytes means yt-dlp moved on to the next format.
            if bytes < lastDownloaded, stage < stages - 1 {
                completedBytes += lastDownloaded
                stage += 1
            }
            lastDownloaded = bytes
            let fraction = total.map { $0 > 0 ? min(1, downloaded / $0) : 0 } ?? 0
            return (Double(stage) + fraction, completedBytes + bytes)
        }
    }
}

// MARK: - JSON

struct YtDlpInfo: Decodable {
    let title: String?
    let thumbnail: String?
    let webpageURL: String?
    let extractorKey: String?
    let isLive: Bool?
    let formats: [YtDlpFormat]?

    enum CodingKeys: String, CodingKey {
        case title, thumbnail, formats
        case webpageURL = "webpage_url"
        case extractorKey = "extractor_key"
        case isLive = "is_live"
    }
}

struct YtDlpFormat: Decodable {
    let formatID: String
    let ext: String?
    let width: Int?
    let height: Int?
    let fps: Double?
    let vcodec: String?
    let acodec: String?
    let tbr: Double?
    let filesize: Int64?
    let filesizeApprox: Int64?
    let protocolName: String?
    let formatNote: String?
    let language: String?
    let languagePreference: Int?

    enum CodingKeys: String, CodingKey {
        case ext, width, height, fps, vcodec, acodec, tbr, filesize, language
        case formatID = "format_id"
        case filesizeApprox = "filesize_approx"
        case protocolName = "protocol"
        case formatNote = "format_note"
        case languagePreference = "language_preference"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatID = try container.decode(String.self, forKey: .formatID)
        ext = try container.decodeIfPresent(String.self, forKey: .ext)
        width = try container.decodeIfPresent(Int.self, forKey: .width)
        height = try container.decodeIfPresent(Int.self, forKey: .height)
        fps = try container.decodeIfPresent(Double.self, forKey: .fps)
        vcodec = try container.decodeIfPresent(String.self, forKey: .vcodec)
        acodec = try container.decodeIfPresent(String.self, forKey: .acodec)
        tbr = try container.decodeIfPresent(Double.self, forKey: .tbr)
        // Sizes are sometimes floats in yt-dlp's JSON.
        filesize = (try? container.decodeIfPresent(Int64.self, forKey: .filesize))
            ?? (try? container.decodeIfPresent(Double.self, forKey: .filesize)).flatMap { $0.map(Int64.init) }
        filesizeApprox = (try? container.decodeIfPresent(Int64.self, forKey: .filesizeApprox))
            ?? (try? container.decodeIfPresent(Double.self, forKey: .filesizeApprox)).flatMap { $0.map(Int64.init) }
        protocolName = try container.decodeIfPresent(String.self, forKey: .protocolName)
        formatNote = try container.decodeIfPresent(String.self, forKey: .formatNote)
        language = try container.decodeIfPresent(String.self, forKey: .language)
        languagePreference = try? container.decodeIfPresent(Int.self, forKey: .languagePreference)
    }

    var hasVideo: Bool {
        guard let vcodec else { return width != nil || height != nil }
        return vcodec != "none"
    }

    var hasAudio: Bool {
        guard let acodec else { return false }
        return acodec != "none"
    }

    var mediaFormat: MediaFormat {
        let fromExtension = ext.flatMap { MediaFormat(pathExtension: $0) }
        if !hasVideo, fromExtension == .mp4 { return .m4a }
        if hasVideo, fromExtension == .m4a { return .mp4 }
        return fromExtension ?? (hasVideo ? .mp4 : .m4a)
    }
}
