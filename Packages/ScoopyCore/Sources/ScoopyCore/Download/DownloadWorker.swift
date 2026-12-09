import Foundation

/// Runs one job end to end: fetch tracks → post-process → subtitles → clean up.
struct DownloadWorker: Sendable {
    let job: DownloadJob
    let http: any HTTPClient
    let transcoder: (any Transcoder)?
    var externalBackend: YtDlpBackend?
    let onPhase: @Sendable (DownloadPhase) -> Void
    let onProgress: @Sendable (DownloadProgress) -> Void

    func run() async throws -> URL {
        let workDirectory = job.workDirectory
        do {
            try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(job).write(to: workDirectory.appending(path: "job.json"))
        } catch {
            throw ScoopyError.fileSystem(error.localizedDescription)
        }

        Log.download.info("Starting \(job.title, privacy: .public) [\(job.media.summary, privacy: .public)]")
        onPhase(.downloading)
        let reporter = ProgressReporter(onUpdate: onProgress)
        let headers = job.media.headers

        let video: DownloadedTrack
        var audio: DownloadedTrack?
        switch job.media.source {
        case .separate(let videoSource, let audioSource):
            await reporter.register("video", weight: 0.85)
            await reporter.register("audio", weight: 0.15)
            async let videoTrack = fetch(videoSource, format: job.media.primary.format, name: "video", headers: headers, workDirectory: workDirectory, reporter: reporter)
            async let audioTrack = fetch(audioSource, format: job.media.audio?.format ?? .m4a, name: "audio", headers: headers, workDirectory: workDirectory, reporter: reporter)
            (video, audio) = try await (videoTrack, audioTrack)
        default:
            await reporter.register("video", weight: 1)
            video = try await fetch(job.media.source, format: job.media.primary.format, name: "video", headers: headers, workDirectory: workDirectory, reporter: reporter)
        }
        await reporter.flush()

        try Task.checkCancellation()
        onPhase(.processing)
        let output = try await PostProcessor(transcoder: transcoder).finish(PostProcessor.Request(
            video: video,
            audio: audio,
            option: job.postProcessing,
            audioFormat: job.audioFormat,
            title: job.title,
            destination: job.destinationDirectory,
            workDirectory: workDirectory
        ))

        await downloadSubtitles(next: output, headers: headers)
        try? FileManager.default.removeItem(at: workDirectory)
        return output
    }

    // MARK: - Tracks

    private func fetch(
        _ source: MediaSource,
        format: MediaFormat,
        name: String,
        headers: [String: String],
        workDirectory: URL,
        reporter: ProgressReporter
    ) async throws -> DownloadedTrack {
        switch source {
        case .http(let url):
            let file = try await HTTPFileDownloader(http: http)
                .download(url, headers: headers, workDirectory: workDirectory, trackName: name, reporter: reporter)
            return DownloadedTrack(url: file, format: format, isSegmented: false)
        case .hls(let url):
            let track = try await HLSTrackResolver(http: http).track(for: url, headers: headers)
            return try await SegmentDownloader(http: http)
                .download(track, headers: headers, workDirectory: workDirectory, trackName: name, reporter: reporter)
        case .segments(let track):
            return try await SegmentDownloader(http: http)
                .download(track, headers: headers, workDirectory: workDirectory, trackName: name, reporter: reporter)
        case .external(let media):
            guard let externalBackend else { throw ScoopyError.unsupportedContent("yt-dlp") }
            return try await externalBackend.download(media, headers: headers, workDirectory: workDirectory, trackName: name, reporter: reporter)
        case .separate(let video, _):
            // Nested separation isn't produced by extractors; download the video part.
            return try await fetch(video, format: format, name: name, headers: headers, workDirectory: workDirectory, reporter: reporter)
        }
    }

    /// Saves subtitle files beside the video as `<name>.<language>.vtt`. Failures are not fatal.
    private func downloadSubtitles(next output: URL, headers: [String: String]) async {
        let base = output.deletingPathExtension()
        for subtitle in job.subtitles {
            do {
                let (data, _) = try await http.get(subtitle.url, headers: headers)
                let language = subtitle.language ?? subtitle.label ?? "sub"
                let target = base.appendingPathExtension(FileNaming.sanitized(language)).appendingPathExtension(subtitle.format.fileExtension)
                try data.write(to: target)
            } catch {
                Log.download.info("Subtitle download failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
