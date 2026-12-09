import Foundation

/// Turns downloaded tracks into the final file the user asked for.
struct PostProcessor: Sendable {
    let transcoder: (any Transcoder)?

    struct Request: Sendable {
        let video: DownloadedTrack
        let audio: DownloadedTrack?
        let option: PostProcessingOption
        let audioFormat: AudioFormatPreference
        let title: String
        let destination: URL
        let workDirectory: URL
    }

    func finish(_ request: Request) async throws -> URL {
        switch request.option {
        case .audioOnly:
            return try await extractAudio(request)
        case .none, .mp4:
            if let audio = request.audio {
                return try await mux(video: request.video, audio: audio, request: request)
            }
            return try await finalizeSingle(request.video, request: request)
        }
    }

    // MARK: - Single file

    private func finalizeSingle(_ track: DownloadedTrack, request: Request) async throws -> URL {
        let wantsMP4 = request.option == .mp4
        let needsRemux = track.format == .ts || track.isSegmented || (wantsMP4 && track.format != .mp4)

        guard needsRemux else {
            return try move(track.url, title: request.title, pathExtension: track.format.fileExtension, request: request)
        }

        // TS and fragmented MP4 play better (and seek faster) as regular MP4.
        let isAudio = track.format.kind == .audio
        let output = request.workDirectory.appending(path: isAudio ? "final.m4a" : "final.mp4")
        if let transcoder {
            do {
                try await transcoder.run(["-i", track.url.path(percentEncoded: false), "-c", "copy", "-movflags", "+faststart", output.path(percentEncoded: false)])
                return try move(output, title: request.title, pathExtension: output.pathExtension, request: request)
            } catch is CancellationError {
                throw CancellationError()
            } catch where wantsMP4 && !track.format.isMP4Compatible {
                try await transcoder.run(["-i", track.url.path(percentEncoded: false)] + Self.mp4EncodeArguments + [output.path(percentEncoded: false)])
                return try move(output, title: request.title, pathExtension: "mp4", request: request)
            } catch {
                Log.postProcessing.error("Remux failed, keeping original: \(error.localizedDescription, privacy: .public)")
            }
        } else if track.format == .mp4 || track.format == .m4a {
            if (try? await AVFoundationMuxer.remux(track.url, to: output)) != nil {
                return try move(output, title: request.title, pathExtension: output.pathExtension, request: request)
            }
        } else if wantsMP4 {
            throw ScoopyError.ffmpegUnavailable
        }
        return try move(track.url, title: request.title, pathExtension: track.format.fileExtension, request: request)
    }

    // MARK: - Muxing

    private func mux(video: DownloadedTrack, audio: DownloadedTrack, request: Request) async throws -> URL {
        let bothWebM = video.format == .webm && audio.format == .webm
        let mp4Family = video.format.isMP4Compatible && (audio.format.isMP4Compatible || audio.format == .m4a)
        let pathExtension = request.option == .mp4 || mp4Family ? "mp4" : bothWebM ? "webm" : "mkv"
        let output = request.workDirectory.appending(path: "final.\(pathExtension)")

        if let transcoder {
            var arguments = [
                "-i", video.url.path(percentEncoded: false),
                "-i", audio.url.path(percentEncoded: false),
                "-map", "0:v:0", "-map", "1:a:0"
            ]
            if pathExtension == "mp4" && !mp4Family {
                arguments += Self.mp4EncodeArguments
            } else {
                arguments += ["-c", "copy"]
                if pathExtension == "mp4" { arguments += ["-movflags", "+faststart"] }
            }
            try await transcoder.run(arguments + [output.path(percentEncoded: false)])
        } else if mp4Family {
            try await AVFoundationMuxer.mux(video: video.url, audio: audio.url, to: output)
        } else {
            throw ScoopyError.ffmpegUnavailable
        }
        return try move(output, title: request.title, pathExtension: pathExtension, request: request)
    }

    // MARK: - Audio only

    private func extractAudio(_ request: Request) async throws -> URL {
        let source = request.audio ?? request.video
        if request.audioFormat == .original, source.format.kind == .audio, !source.isSegmented {
            return try move(source.url, title: request.title, pathExtension: source.format.fileExtension, request: request)
        }
        guard let transcoder else {
            if source.format.kind == .audio {
                return try move(source.url, title: request.title, pathExtension: source.format.fileExtension, request: request)
            }
            throw ScoopyError.ffmpegUnavailable
        }

        let input = source.url.path(percentEncoded: false)
        switch request.audioFormat {
        case .mp3:
            let output = request.workDirectory.appending(path: "final.mp3")
            try await transcoder.run(["-i", input, "-vn", "-c:a", "libmp3lame", "-q:a", "2", output.path(percentEncoded: false)])
            return try move(output, title: request.title, pathExtension: "mp3", request: request)
        case .m4a, .original:
            let output = request.workDirectory.appending(path: "final.m4a")
            do {
                try await transcoder.run(["-i", input, "-vn", "-c:a", "copy", output.path(percentEncoded: false)])
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Source audio isn't AAC; encode it.
                try await transcoder.run(["-i", input, "-vn", "-c:a", "aac", "-b:a", "256k", output.path(percentEncoded: false)])
            }
            return try move(output, title: request.title, pathExtension: "m4a", request: request)
        }
    }

    // MARK: - Helpers

    /// Hardware H.264 + AAC, used only when stream-copying into MP4 isn't possible.
    private static let mp4EncodeArguments = ["-c:v", "h264_videotoolbox", "-q:v", "65", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]

    private func move(_ file: URL, title: String, pathExtension: String, request: Request) throws -> URL {
        let target = FileNaming.uniqueURL(in: request.destination, name: title, pathExtension: pathExtension)
        do {
            try FileManager.default.moveItem(at: file, to: target)
        } catch {
            throw ScoopyError.fileSystem(error.localizedDescription)
        }
        return target
    }
}
