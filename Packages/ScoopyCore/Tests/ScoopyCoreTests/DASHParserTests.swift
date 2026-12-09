import Foundation
import Testing
@testable import ScoopyCore

@Suite("DASH parser")
struct DASHParserTests {
    private let manifestURL = testURL("https://media.example.com/movie/manifest.mpd")

    @Test func parsesSegmentTemplateWithNumberAndTimeline() throws {
        let variants = try DASHParser.parse(try Fixture.data("template.mpd"), manifestURL: manifestURL)

        // The DRM-protected 4K adaptation set and the text track are skipped.
        #expect(variants.count == 3)
        #expect(!variants.contains { $0.height == 2160 })

        let video = try #require(variants.first { $0.height == 1080 })
        #expect(video.width == 1920)
        #expect(video.videoCodec == "avc1.640028")
        #expect(abs((video.frameRate ?? 0) - 29.97) < 0.01)
        #expect(video.audioGroupID == "dash-audio")
        #expect(!video.hasAudio)
        #expect(video.estimatedSize == 12_000_000)

        guard case .segments(let videoTrack) = video.source else {
            Issue.record("Expected segments")
            return
        }
        #expect(videoTrack.initialization?.url == testURL("https://media.example.com/movie/v1080/init.mp4"))
        #expect(videoTrack.segments.count == 5)
        #expect(videoTrack.segments.first?.url == testURL("https://media.example.com/movie/v1080/seg-00001.m4s"))
        #expect(videoTrack.segments.last?.url == testURL("https://media.example.com/movie/v1080/seg-00005.m4s"))

        let audio = try #require(variants.first { $0.isAudioOnly })
        #expect(audio.language == "en")
        #expect(audio.isDefault)
        #expect(audio.groupID == "dash-audio")
        guard case .segments(let audioTrack) = audio.source else {
            Issue.record("Expected segments")
            return
        }
        // 4 entries from r=3, plus one from r=-1 filling the remaining 4 s of the 20 s period.
        #expect(audioTrack.segments.map(\.url.lastPathComponent) == ["0.m4s", "192000.m4s", "384000.m4s", "576000.m4s", "768000.m4s"])
    }

    @Test func parsesSegmentListAndSegmentBase() throws {
        let variants = try DASHParser.parse(try Fixture.data("list.mpd"), manifestURL: manifestURL)
        let video = try #require(variants.first { $0.hasVideo })
        #expect(video.format == .webm)
        guard case .segments(let track) = video.source else {
            Issue.record("Expected segments")
            return
        }
        #expect(track.initialization?.byteRange == ByteRange(offset: 0, length: 500))
        #expect(track.segments.map(\.byteRange) == [ByteRange(offset: 500, length: 1000), ByteRange(offset: 1500, length: 1500)])

        let audio = try #require(variants.first { $0.isAudioOnly })
        #expect(audio.source == .http(testURL("https://media.example.com/clip-audio.webm")))
        #expect(audio.format == .webm)
    }

    @Test func rejectsFullyProtectedManifest() {
        #expect(throws: ScoopyError.drmProtected) {
            try DASHParser.parse(try Fixture.data("drm.mpd"), manifestURL: manifestURL)
        }
    }

    @Test func rejectsDynamicManifest() {
        #expect(throws: ScoopyError.liveStreamNotSupported) {
            try DASHParser.parse(try Fixture.data("live.mpd"), manifestURL: manifestURL)
        }
    }

    @Test(arguments: [
        ("PT20S", 20.0),
        ("PT1H2M3.5S", 3723.5),
        ("P1DT2H", 93_600.0),
        ("PT0.25S", 0.25)
    ])
    func parsesDurations(value: String, seconds: Double) {
        #expect(DASHParser.parseISODuration(value) == seconds)
    }
}
