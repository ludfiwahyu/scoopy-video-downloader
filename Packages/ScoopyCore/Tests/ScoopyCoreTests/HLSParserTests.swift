import Foundation
import Testing
@testable import ScoopyCore

@Suite("HLS parser")
struct HLSParserTests {
    private let base = testURL("https://cdn.example.com/show/master.m3u8")

    @Test func parsesMultivariantPlaylist() throws {
        guard case .multivariant(let playlist) = try HLSParser.parse(try Fixture.text("master.m3u8"), baseURL: base) else {
            Issue.record("Expected a multivariant playlist")
            return
        }
        #expect(playlist.variants.count == 3)
        let first = try #require(playlist.variants.first)
        #expect(first.width == 640 && first.height == 360)
        #expect(first.codecs == ["avc1.4d401e", "mp4a.40.2"])
        #expect(first.averageBandwidth == 700_000)
        #expect(first.frameRate == 29.97)
        #expect(first.audioGroupID == "aac")
        #expect(first.url == testURL("https://cdn.example.com/show/video/360.m3u8"))

        // EXT-X-DEFINE substitution.
        #expect(playlist.variants[1].url == testURL("https://cdn.example.com/show/video/1080.m3u8"))

        let audio = playlist.renditions.filter { $0.kind == .audio }
        #expect(audio.map(\.language) == ["en", "id"])
        #expect(audio.first?.isDefault == true)
        #expect(playlist.renditions.contains { $0.kind == .subtitles })
    }

    @Test func buildsVariantsWithSeparateAudio() throws {
        let playlist = try HLSParser.parse(try Fixture.text("master.m3u8"), baseURL: base)
        let variants = HLSVariantBuilder.variants(from: playlist, playlistURL: base, headers: ["Referer": "https://example.com"])

        let video = variants.filter(\.hasVideo)
        let audio = variants.filter(\.isAudioOnly)
        #expect(video.count == 3)
        #expect(audio.count == 2)
        #expect(video.allSatisfy { $0.audioGroupID == "aac" && !$0.hasAudio })
        #expect(audio.allSatisfy { $0.groupID == "aac" })
        #expect(variants.allSatisfy { $0.headers["Referer"] == "https://example.com" })
        #expect(video.first?.videoCodec == "avc1.4d401e")
    }

    @Test func parsesMediaPlaylistWithEncryptionAndByteRanges() throws {
        let url = testURL("https://cdn.example.com/v/index.m3u8")
        guard case .media(let media) = try HLSParser.parse(try Fixture.text("media_aes.m3u8"), baseURL: url) else {
            Issue.record("Expected a media playlist")
            return
        }
        #expect(media.isComplete)
        #expect(media.mediaSequence == 10)
        #expect(media.segments.count == 4)
        #expect(media.totalDuration == 18.5)
        #expect(media.container == .ts)

        let first = media.segments[0]
        #expect(first.url == testURL("https://cdn.example.com/v/seg10.ts"))
        #expect(first.sequenceNumber == 10)
        #expect(first.key?.url == testURL("https://cdn.example.com/v/key.bin"))
        #expect(first.key?.iv == Data((0..<16).map { UInt8($0) }))

        // METHOD=NONE clears the key; BYTERANGE without offset continues after the previous range.
        #expect(media.segments[2].key == nil)
        #expect(media.segments[2].byteRange == ByteRange(offset: 0, length: 1000))
        #expect(media.segments[3].byteRange == ByteRange(offset: 1000, length: 500))
    }

    @Test func detectsLiveFragmentedPlaylist() throws {
        let url = testURL("https://cdn.example.com/live/index.m3u8")
        guard case .media(let media) = try HLSParser.parse(try Fixture.text("media_fmp4_live.m3u8"), baseURL: url) else {
            Issue.record("Expected a media playlist")
            return
        }
        #expect(!media.isComplete)
        #expect(media.initialization?.url == testURL("https://cdn.example.com/live/init.mp4"))
        #expect(media.container == .mp4)
    }

    @Test func rejectsDRM() throws {
        #expect(throws: ScoopyError.drmProtected) {
            try HLSParser.parse(try Fixture.text("drm.m3u8"), baseURL: base)
        }
    }

    @Test func rejectsNonPlaylists() {
        #expect(throws: ScoopyError.self) {
            try HLSParser.parse("<html></html>", baseURL: base)
        }
    }

    @Test(arguments: [
        (#"A=1,B="x,y",C=z"#, ["A": "1", "B": "x,y", "C": "z"]),
        (#"URI="a.m3u8",DEFAULT=YES"#, ["URI": "a.m3u8", "DEFAULT": "YES"])
    ])
    func parsesAttributeLists(input: String, expected: [String: String]) {
        #expect(HLSParser.attributes(of: input, tag: "") == expected)
    }

    @Test func derivesDefaultIVFromSequenceNumber() {
        let iv = SegmentDecryptor.defaultIV(sequenceNumber: 258)
        #expect(iv.count == 16)
        #expect(Array(iv.suffix(2)) == [0x01, 0x02])
        #expect(iv.prefix(14).allSatisfy { $0 == 0 })
    }
}
