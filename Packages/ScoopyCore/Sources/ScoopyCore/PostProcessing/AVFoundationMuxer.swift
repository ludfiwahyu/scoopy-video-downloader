@preconcurrency import AVFoundation
import Foundation

/// Native fallback for combining or re-wrapping MP4-family files when FFmpeg isn't installed.
enum AVFoundationMuxer {
    /// Combines a video file and an audio file into one MP4 without re-encoding.
    static func mux(video: URL, audio: URL, to output: URL) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)

        let duration = try await videoAsset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)

        for track in try await videoAsset.loadTracks(withMediaType: .video) {
            let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            try target?.insertTimeRange(range, of: track, at: .zero)
            target?.preferredTransform = try await track.load(.preferredTransform)
        }
        for track in try await audioAsset.loadTracks(withMediaType: .audio) {
            let audioDuration = try await audioAsset.load(.duration)
            let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            try target?.insertTimeRange(CMTimeRange(start: .zero, duration: min(duration, audioDuration)), of: track, at: .zero)
        }
        try await export(composition, to: output)
    }

    /// Re-wraps a (fragmented) MP4 into a regular one.
    static func remux(_ input: URL, to output: URL) async throws {
        try await export(AVURLAsset(url: input), to: output)
    }

    private static func export(_ asset: AVAsset, to output: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw ScoopyError.postProcessingFailed("export session unavailable")
        }
        try? FileManager.default.removeItem(at: output)
        do {
            try await session.export(to: output, as: .mp4)
        } catch {
            throw ScoopyError.postProcessingFailed(error.localizedDescription)
        }
    }
}
