import Foundation
import Testing
@testable import ScoopyCore

@Suite("yt-dlp errors and progress")
struct YtDlpErrorAndProgressTests {
    @Test(arguments: [
        ("unable to download video data: HTTP Error 403: Forbidden", ScoopyError.httpStatus(403)),
        ("[youtube] abc: Private video. Sign in if you've been granted access to this video", .loginRequired),
        ("[youtube] abc: Sign in to confirm your age. This video may be inappropriate for some users.", .loginRequired),
        ("Unsupported URL: https://example.com/page", .noMediaFound),
        ("[vimeo] 123: The uploader has not made this video available in your country", .geoBlocked),
        ("This video is DRM protected", .drmProtected),
        ("[download] Got error: No space left on device", .fileSystem("The disk is full.")),
        ("Unable to download webpage: <urlopen error [Errno 8] nodename nor servname provided>", .httpStatus(408))
    ])
    func classifiesErrors(message: String, expected: ScoopyError) {
        #expect(YtDlpErrorClassifier.classify(message) == expected)
    }

    @Test func forbiddenIsRetried() {
        #expect(ScoopyError.httpStatus(403).isTransient)
        #expect(!ScoopyError.loginRequired.isTransient)
    }

    @Test func tracksProgressAcrossVideoAndAudio() throws {
        let tracker = StageTracker(stages: 2)
        #expect(tracker.update(from: "[download] something else") == nil)

        let half = try #require(tracker.update(from: "SCOOPY 500 1000 NA"))
        #expect(half.units == 0.5)
        #expect(half.bytes == 500)

        _ = tracker.update(from: "SCOOPY 1000 1000 NA")
        // The byte count dropping means the audio stream started.
        let audio = try #require(tracker.update(from: "SCOOPY 50 200 NA"))
        #expect(audio.units == 1.25)
        #expect(audio.bytes == 1050)

        // Unknown totals fall back to the estimate.
        let estimated = try #require(StageTracker(stages: 1).update(from: "SCOOPY 300 NA 600"))
        #expect(estimated.units == 0.5)
    }
}
