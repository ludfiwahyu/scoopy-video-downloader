import Foundation
import Testing
@testable import ScoopyCore

@Suite("Quality selector")
struct QualitySelectorTests {

    // MARK: - Fixtures

    private static func video(_ id: String, _ width: Int, _ height: Int, _ format: MediaFormat, bitrate: Int = 0, codec: String? = nil, audioGroup: String? = nil) -> MediaVariant {
        MediaVariant(
            id: id,
            source: .http(URL(string: "https://example.com/\(id)")!),
            format: format,
            width: width,
            height: height,
            bitrate: bitrate,
            videoCodec: codec,
            audioGroupID: audioGroup,
            hasVideo: true,
            hasAudio: audioGroup == nil
        )
    }

    private static func audio(_ id: String, language: String?, bitrate: Int, isDefault: Bool = false, format: MediaFormat = .m4a, group: String = "a") -> MediaVariant {
        MediaVariant(
            id: id,
            source: .http(URL(string: "https://example.com/\(id)")!),
            format: format,
            bitrate: bitrate,
            language: language,
            groupID: group,
            isDefault: isDefault,
            hasVideo: false,
            hasAudio: true
        )
    }

    private static let mixed: [MediaVariant] = [
        video("webm-2160", 3840, 2160, .webm, bitrate: 15_000_000, codec: "vp09"),
        video("mp4-1080", 1920, 1080, .mp4, bitrate: 5_000_000),
        video("webm-1080", 1920, 1080, .webm, bitrate: 6_000_000, codec: "vp09"),
        video("hls-720", 1280, 720, .hls, bitrate: 2_500_000),
        video("mp4-480", 854, 480, .mp4, bitrate: 1_000_000),
        video("portrait-1080", 1080, 1920, .mp4, bitrate: 4_000_000)
    ]

    private func select(_ variants: [MediaVariant], _ preferences: SelectionPreferences) -> SelectedMedia? {
        let result = ExtractionResult(title: "t", pageURL: testURL("https://example.com"), variants: variants, extractorID: "test")
        if case .selected(let media) = QualitySelector(preferences: preferences).select(from: result) {
            return media
        }
        return nil
    }

    // MARK: - Tests

    @Test(arguments: [
        (QualityPreference.best, "webm-2160"),
        (.max2160p, "webm-2160"),
        (.max1080p, "mp4-1080"),
        (.max720p, "hls-720"),
        (.max480p, "mp4-480"),
        // Nothing fits: fall back to the smallest video.
        (.max360p, "mp4-480")
    ])
    func appliesResolutionLimits(preference: QualityPreference, expected: String) {
        #expect(select(Self.mixed, SelectionPreferences(quality: preference))?.primary.id == expected)
    }

    @Test func preferMP4BreaksTiesOnly() {
        let preferMP4 = SelectionPreferences(quality: .max1080p, preferMP4: true)
        #expect(select(Self.mixed, preferMP4)?.primary.id == "mp4-1080")

        let byBitrate = SelectionPreferences(quality: .max1080p, preferMP4: false)
        #expect(select(Self.mixed, byBitrate)?.primary.id == "webm-1080")
    }

    @Test func forceMP4SkipsHigherNonMP4Renditions() {
        let forced = SelectionPreferences(quality: .best, forceMP4: true)
        #expect(select(Self.mixed, forced)?.primary.id == "mp4-1080")
    }

    @Test func customLimitIsOrientationIndependent() {
        let custom = SelectionPreferences(quality: .custom, customMaxWidth: 1080, customMaxHeight: 1920)
        let picked = select(Self.mixed, custom)?.primary
        #expect(picked?.height == 1080 || picked?.height == 1920)
        #expect(picked?.id != "webm-2160")
    }

    @Test func pairsVideoWithPreferredAudioLanguage() {
        let variants = [
            Self.video("v", 1920, 1080, .hls, audioGroup: "a"),
            Self.audio("en", language: "en", bitrate: 128_000, isDefault: true),
            Self.audio("id", language: "id", bitrate: 96_000),
            Self.audio("other-group", language: "id", bitrate: 320_000, group: "b")
        ]
        let indonesian = select(variants, SelectionPreferences(preferredAudioLanguages: ["id-ID", "en"]))
        #expect(indonesian?.audio?.id == "id")
        if case .separate = indonesian?.source {} else { Issue.record("Expected separate audio and video") }

        let noPreference = select(variants, SelectionPreferences())
        #expect(noPreference?.audio?.id == "en")
    }

    @Test func audioOnlyPrefersAudioRenditions() {
        let variants = Self.mixed + [Self.audio("aac", language: nil, bitrate: 128_000), Self.audio("aac-hi", language: nil, bitrate: 256_000)]
        let media = select(variants, SelectionPreferences(postProcessing: .audioOnly))
        #expect(media?.primary.id == "aac-hi")
        #expect(media?.audio == nil)
    }

    @Test func audioOnlyFallsBackToSmallestVideo() {
        let media = select(Self.mixed, SelectionPreferences(postProcessing: .audioOnly))
        #expect(media?.primary.id == "mp4-480")
    }

    @Test func askReturnsRankedChoices() {
        let result = ExtractionResult(title: "t", pageURL: testURL("https://example.com"), variants: Self.mixed, extractorID: "test")
        guard case .needsUserChoice(let options) = QualitySelector(preferences: SelectionPreferences(quality: .ask)).select(from: result) else {
            Issue.record("Expected a choice")
            return
        }
        #expect(options.first?.id == "webm-2160")
        #expect(options.count == Self.mixed.count)
    }

    @Test func liveVariantsAreNeverSelected() {
        var live = Self.video("live", 1920, 1080, .hls)
        live.isLive = true
        #expect(select([live], SelectionPreferences()) == nil)
    }

    @Test(arguments: [
        (3840, 2160, "4K"),
        (2560, 1440, "1440p"),
        (1920, 1080, "1080p"),
        (1080, 1920, "1080p"),
        (640, 360, "360p")
    ])
    func labelsResolutions(width: Int, height: Int, label: String) {
        #expect(Self.video("x", width, height, .mp4).resolutionLabel == label)
    }
}
