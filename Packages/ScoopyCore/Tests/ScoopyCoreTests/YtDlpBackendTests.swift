import Foundation
import Testing
@testable import ScoopyCore

@Suite("yt-dlp backend")
struct YtDlpBackendTests {
    private func result() throws -> ExtractionResult {
        let info = try JSONDecoder().decode(YtDlpInfo.self, from: try Fixture.data("ytdlp_bigbuckbunny.json"))
        return try YtDlpBackend.result(from: info, request: ExtractionRequest(url: testURL("https://youtu.be/aqz-KE-bpKQ")))
    }

    @Test func mapsFormatsIntoVariants() throws {
        let result = try result()
        #expect(result.title == "Big Buck Bunny 60fps 4K - Official Blender Foundation Short Film")
        #expect(result.extractorID == "yt-dlp:Youtube")
        #expect(result.pageURL == testURL("https://www.youtube.com/watch?v=aqz-KE-bpKQ"))
        #expect(result.thumbnailURL != nil)

        // Storyboards, HLS duplicates, DRC audio and unsupported codecs are filtered out.
        #expect(!result.variants.contains { $0.id.hasSuffix("-drc") })
        #expect(!result.variants.contains { $0.audioCodec?.hasPrefix("iamf") ?? false })
        #expect(result.variants.allSatisfy { variant in
            if case .external = variant.source { return true }
            return false
        })

        let maxHeight = result.variants.compactMap(\.height).max()
        #expect(maxHeight == 2160)
        let audioOnly = result.variants.filter(\.isAudioOnly)
        #expect(!audioOnly.isEmpty)
        #expect(audioOnly.allSatisfy { $0.groupID == "ytdlp-audio" })

        // Format 18 is muxed (360p with sound) and needs no separate audio.
        let muxed = try #require(result.variants.first { $0.id == "ytdlp-18" })
        #expect(muxed.hasVideo && muxed.hasAudio && muxed.audioGroupID == nil)
    }

    @Test func bestSelectionMergesVideoAndAudio() throws {
        let result = try result()
        guard case .selected(let media) = QualitySelector(preferences: SelectionPreferences(quality: .max1080p)).select(from: result) else {
            Issue.record("Expected a selection")
            return
        }
        #expect(media.primary.height == 1080)
        #expect(media.primary.format == .mp4)
        #expect(media.audio?.format == .m4a)
        guard case .external(let external) = media.source else {
            Issue.record("Expected an external source")
            return
        }
        let parts = external.formatSelector.split(separator: "+")
        #expect(parts.count == 2)
        #expect(media.estimatedSize ?? 0 > 0)
    }

    @Test func audioOnlyPicksTheBestAudioStream() throws {
        let result = try result()
        guard case .selected(let media) = QualitySelector(preferences: SelectionPreferences(postProcessing: .audioOnly)).select(from: result) else {
            Issue.record("Expected a selection")
            return
        }
        #expect(media.primary.isAudioOnly)
        #expect(media.audio == nil)
    }

    @Test(arguments: [
        ("https://www.youtube.com/watch?v=abc", true),
        ("https://youtu.be/abc", true),
        ("https://m.youtube.com/shorts/abc", true),
        ("https://vimeo.com/123", true),
        ("https://www.example.com/video", false),
        ("https://notyoutube.com/watch", false)
    ])
    func routesPopularSitesToYtDlp(url: String, preferred: Bool) {
        #expect(YtDlpBackend.isPreferred(for: URL(string: url)!) == preferred)
    }
}
