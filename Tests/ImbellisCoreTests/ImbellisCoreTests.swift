import XCTest
@testable import ImbellisCore

final class ImbellisCoreTests: XCTestCase {
    // MARK: Version

    func testYtdlpVersionOrdering() {
        XCTAssertLessThan(YtdlpVersion("2025.12.31"), YtdlpVersion("2026.01.01"))
        XCTAssertLessThan(YtdlpVersion("2026.12.12"), YtdlpVersion("2026.12.22.232701"))
        XCTAssertLessThan(YtdlpVersion("2026.12.12"), YtdlpVersion("2026.12.12.000001"))
        XCTAssertEqual(YtdlpVersion("2026.12.12"), YtdlpVersion("v2026.12.12"))
        XCTAssertEqual(YtdlpVersion("2026.12.12.0"), YtdlpVersion("2026.12.12"))
        XCTAssertGreaterThan(YtdlpVersion("2026.10.01"), YtdlpVersion("2026.9.30"))
        XCTAssertFalse(YtdlpVersion("nightly").isValid)
    }

    func testExpectedSHA256Parsing() {
        let sums = """
        1111111111111111111111111111111111111111111111111111111111111111  2026.12.12.tar.gz
        64dc23fcd1838b1c085d20b4e60c63add7d8847f93348f58f28dc91ddf9a07cf *yt-dlp
        ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff  other
        """
        XCTAssertEqual(
            YtdlpRelease.expectedSHA256(from: sums),
            "64dc23fcd1838b1c085d20b4e60c63add7d8847f93348f58f28dc91ddf9a07cf"
        )
        XCTAssertNil(YtdlpRelease.expectedSHA256(from: "not a checksum file"))
    }

    func testReleaseDecoding() throws {
        let json = """
        {
          "tag_name": "2026.12.12",
          "html_url": "https://github.com/yt-dlp/yt-dlp/releases/tag/2026.12.12",
          "name": "yt-dlp 2026.12.12",
          "published_at": "2026-12-12T00:00:00Z",
          "body": "Release notes https://example.com/notes",
          "assets": [
            {"name": "SHA2-256SUMS", "browser_download_url": "https://example.com/SHA2-256SUMS", "size": 1595},
            {"name": "yt-dlp", "browser_download_url": "https://example.com/yt-dlp", "size": 3080686}
          ]
        }
        """
        let release = try JSONDecoder().decode(YtdlpRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.tagName, "2026.12.12")
        XCTAssertEqual(release.archiveURL?.absoluteString, "https://example.com/yt-dlp")
        XCTAssertEqual(release.checksumsURL?.absoluteString, "https://example.com/SHA2-256SUMS")
        XCTAssertEqual(release.archiveSize, 3_080_686)
        XCTAssertEqual(release.primaryLink?.absoluteString, "https://example.com/notes")
    }

    // MARK: URLs

    func testURLNormalization() {
        XCTAssertEqual(URLTools.normalize("youtu.be/abc123")?.absoluteString, "https://youtu.be/abc123")
        XCTAssertEqual(URLTools.normalize("  https://example.com/watch?v=1  ")?.absoluteString, "https://example.com/watch?v=1")
        XCTAssertNil(URLTools.normalize("not a url"))
        XCTAssertNil(URLTools.normalize("ftp://example.com/file"))
        XCTAssertNil(URLTools.normalize("javascript:alert(1)"))
        XCTAssertNil(URLTools.normalize(""))
    }

    func testExtractFirstURL() {
        XCTAssertEqual(
            URLTools.extractFirstURL(from: "Look at this: https://youtu.be/abc123!"),
            "https://youtu.be/abc123"
        )
        XCTAssertEqual(
            URLTools.extractFirstURL(from: "https://example.com/watch?v=1&t=2."),
            "https://example.com/watch?v=1&t=2"
        )
        XCTAssertEqual(
            URLTools.extractFirstURL(from: "check example.com/video"),
            "https://example.com/video"
        )
        XCTAssertNil(URLTools.extractFirstURL(from: "hello world"))
    }

    func testExtractAllURLsForBatchDownloads() {
        let text = """
        First: https://youtu.be/abc123, second:
        https://vimeo.com/123456 and duplicate https://youtu.be/abc123
        bare example.com/one and example.com/two
        """
        XCTAssertEqual(URLTools.extractAllURLs(from: text), [
            "https://youtu.be/abc123",
            "https://vimeo.com/123456",
            "https://example.com/one",
            "https://example.com/two",
        ])
        XCTAssertEqual(URLTools.extractAllURLs(from: "just words"), [])
        XCTAssertEqual(URLTools.extractAllURLs(from: "https://example.com/watch?v=1."), ["https://example.com/watch?v=1"])
    }

    func testDeepLinkExtraction() {
        let link = URL(string: "imbellis://download?url=https%3A%2F%2Fyoutu.be%2Fabc123")!
        XCTAssertEqual(URLTools.extractSharedURL(from: link), "https://youtu.be/abc123")
        let direct = URL(string: "https://example.com/play?id=7")!
        XCTAssertEqual(URLTools.extractSharedURL(from: direct), "https://example.com/play?id=7")
        XCTAssertNil(URLTools.extractSharedURL(from: URL(string: "imbellis://download")!))
    }

    // MARK: Format planning

    private func format(
        _ id: String, ext: String, height: Double? = nil, fps: Double? = 30,
        vcodec: String = "none", acodec: String = "none", size: Double? = nil,
        approx: Double? = nil, abr: Double? = nil, proto: String = "https"
    ) -> FormatInfo {
        let hasVideo = vcodec != "none"
        let hasAudio = acodec != "none"
        return FormatInfo(
            formatId: id, ext: ext, width: height.map { $0 * 16 / 9 }, height: height, fps: fps,
            vcodec: hasVideo ? vcodec : "none", acodec: hasAudio ? acodec : "none",
            videoExt: hasVideo ? ext : "none", audioExt: hasAudio ? ext : "none",
            resolution: height.map { "\(Int($0))p" } ?? "audio only",
            filesize: size, filesizeApprox: approx, abr: abr, protocolName: proto,
            hasVideo: hasVideo, hasAudio: hasAudio,
            isProgressive: hasVideo && hasAudio, isVideoOnly: hasVideo && !hasAudio,
            isAudioOnly: hasAudio && !hasVideo
        )
    }

    private func sampleInfo() -> VideoInfo {
        VideoInfo(
            id: "abc123", title: "Sample video", uploader: "Uploader", duration: 193,
            formats: [
                format("18", ext: "mp4", height: 360, vcodec: "avc1.42001E", acodec: "mp4a.40.2", size: 4_000_000),
                format("22", ext: "mp4", height: 720, vcodec: "avc1.64001F", acodec: "mp4a.40.2", size: 18_000_000),
                format("299", ext: "mp4", height: 1080, fps: 60, vcodec: "avc1.64002A", size: 80_000_000),
                format("137", ext: "mp4", height: 1080, fps: 30, vcodec: "avc1.640028", size: 40_000_000),
                format("399", ext: "mp4", height: 1080, fps: 60, vcodec: "av01.0.09M.08", size: 30_000_000),
                format("401", ext: "mp4", height: 2160, fps: 60, vcodec: "av01.0.13M.08", size: 120_000_000, approx: 700_000_000),
                format("303", ext: "webm", height: 1080, fps: 60, vcodec: "vp9", size: 70_000_000),
                format("602", ext: "mp4", height: 144, vcodec: "vp09.00.10.08", size: 1_000_000),
                format("140", ext: "m4a", acodec: "mp4a.40.2", size: 3_000_000, abr: 129),
                format("140-drc", ext: "m4a", acodec: "mp4a.40.2", size: 2_900_000, abr: 129),
                format("139", ext: "m4a", acodec: "mp4a.40.2", size: 1_500_000, abr: 48),
                format("251", ext: "webm", acodec: "opus", size: 3_100_000, abr: 130),
                format("hls-1", ext: "mp4", height: 1080, vcodec: "avc1.640028", acodec: "mp4a.40.2", proto: "m3u8_native"),
                format("storyboard", ext: "mhtml", vcodec: "none", acodec: "none"),
            ]
        )
    }

    func testAudioPlansPreferAACAndIncludeWebM() {
        let plans = FormatPlanner.audioPlans(for: sampleInfo())
        XCTAssertEqual(plans.map(\.audioFormatId), ["140", "139", "251"])
        XCTAssertTrue(plans.allSatisfy { $0.mediaType == .audio })
        XCTAssertEqual(plans[0].title, "AAC · 129 kbps")
        XCTAssertEqual(plans[0].selector, "140")
        XCTAssertEqual(plans[2].title, "Opus · 130 kbps · WEBM")
        XCTAssertEqual(plans[2].ext, "webm")
        XCTAssertFalse(plans[2].isPlayableInQuickLook)
    }

    func testVideoPlansIncludeWebMAndFFmpegMergePlans() {
        let plans = FormatPlanner.videoPlans(for: sampleInfo(), preference: .compatibility)
        let selectors = Set(plans.map(\.selector))
        XCTAssertTrue(selectors.contains("18"))
        XCTAssertTrue(selectors.contains("22"))
        XCTAssertTrue(selectors.contains("299+140"))
        XCTAssertTrue(selectors.contains("399+140"))
        XCTAssertTrue(selectors.contains("401+140"))
        // WebM VP9 + WebM Opus is available through FFmpeg merging.
        XCTAssertTrue(selectors.contains("303+251"))
        // MP4-wrapped VP09, HLS and storyboards are still not offered.
        XCTAssertFalse(selectors.contains("602+140"))
        XCTAssertFalse(selectors.contains { $0.contains("hls-1") })
        XCTAssertFalse(selectors.contains { $0.contains("storyboard") })
        // One plan per height + codec + container: 137 (1080p30) loses to 299 (1080p60).
        XCTAssertFalse(selectors.contains("137+140"))
        let h264 = plans.first { $0.selector == "299+140" }
        XCTAssertEqual(h264?.title, "1080p60 · H.264")
        XCTAssertEqual(h264?.sizeBytes, 83_000_000)
        XCTAssertEqual(h264?.isAdaptive, true)
        XCTAssertEqual(h264?.ext, "mp4")
        XCTAssertEqual(h264?.isPlayableInQuickLook, true)
        let webm = plans.first { $0.selector == "303+251" }
        XCTAssertEqual(webm?.title, "1080p60 · VP9 (WEBM)")
        XCTAssertEqual(webm?.ext, "webm")
        XCTAssertEqual(webm?.badge, "Merge · WebM")
        XCTAssertEqual(webm?.isPlayableInQuickLook, false)
        let progressive = plans.first { $0.selector == "22" }
        XCTAssertEqual(progressive?.badge, "Single file")
        XCTAssertEqual(progressive?.isAdaptive, false)
    }

    func testVideoPlansAcceptGenericFormatsWithoutCodecMetadata() {
        let info = VideoInfo(
            id: "generic", title: "Generic direct media", uploader: "Uploader",
            formats: [
                FormatInfo(
                    formatId: "720p", ext: "mp4", width: 1280, height: 720, fps: 30,
                    videoExt: "mp4", protocolName: "https", hasVideo: true, hasAudio: true,
                    isProgressive: true
                ),
                FormatInfo(
                    formatId: "480p", ext: "mp4", width: 854, height: 480, fps: 30,
                    videoExt: "mp4", protocolName: "https", hasVideo: true, hasAudio: true,
                    isProgressive: true
                ),
            ]
        )
        let plans = FormatPlanner.videoPlans(for: info, preference: .compatibility)
        XCTAssertEqual(plans.map(\.selector), ["720p", "480p"])
        XCTAssertEqual(plans[0].title, "720p · MP4")
        XCTAssertEqual(plans[0].ext, "mp4")
        XCTAssertTrue(plans[0].isProgressive)
        XCTAssertFalse(plans[0].isAdaptive)
        XCTAssertEqual(plans[0].badge, "Single file")
        let suggested = FormatPlanner.suggestedPlan(
            for: info, mediaType: .video, preference: .compatibility, maxResolution: 1080
        )
        XCTAssertEqual(suggested?.selector, "720p")

        let adaptive = VideoInfo(
            id: "generic-adaptive", title: "Generic adaptive", uploader: "Uploader",
            formats: [
                FormatInfo(
                    formatId: "v", ext: "mp4", width: 1920, height: 1080, fps: 30,
                    videoExt: "mp4", protocolName: "https", hasVideo: true, isVideoOnly: true
                ),
                FormatInfo(
                    formatId: "a", ext: "m4a", acodec: "mp4a.40.2", audioExt: "m4a",
                    abr: 128, protocolName: "https", hasAudio: true, isAudioOnly: true
                ),
            ]
        )
        let merged = FormatPlanner.videoPlans(for: adaptive, preference: .compatibility)
        XCTAssertEqual(merged.first?.selector, "v+a")
        XCTAssertEqual(merged.first?.title, "1080p · MP4")
        XCTAssertTrue(merged.first?.isAdaptive ?? false)
    }

    func testSuggestedPlanRespectsPreferenceAndCap() {
        let info = sampleInfo()
        let compat = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .compatibility, maxResolution: 1080)
        XCTAssertEqual(compat?.selector, "299+140")
        XCTAssertEqual(compat?.isSuggested, true)

        let quality = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .quality, maxResolution: 1080)
        XCTAssertEqual(quality?.selector, "399+140")

        let highestQuality = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .quality, maxResolution: 0)
        XCTAssertEqual(highestQuality?.selector, "401+140")

        let cap720 = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .compatibility, maxResolution: 720)
        XCTAssertEqual(cap720?.selector, "22")

        let cap360 = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .compatibility, maxResolution: 360)
        XCTAssertEqual(cap360?.selector, "18")

        // Nothing fits under 240p: choose the smallest available (360p), not the largest.
        let cap240 = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .compatibility, maxResolution: 240)
        XCTAssertEqual(cap240?.selector, "18")

        let audio = FormatPlanner.suggestedPlan(for: info, mediaType: .audio, preference: .compatibility, maxResolution: 1080)
        XCTAssertEqual(audio?.selector, "140")
    }

    func testCompatibilitySacrificesResolutionForH264() {
        let info = VideoInfo(
            id: "trade", title: "Codec trade-off", uploader: "Uploader",
            formats: [
                format("av1-1080", ext: "mp4", height: 1080, fps: 30, vcodec: "av01.0.08M.08", size: 20_000_000),
                format("h264-720", ext: "mp4", height: 720, fps: 30, vcodec: "avc1.64001F", size: 15_000_000),
                format("a140", ext: "m4a", acodec: "mp4a.40.2", size: 4_000_000, abr: 129),
            ]
        )
        let compat = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .compatibility, maxResolution: 1080)
        XCTAssertEqual(compat?.selector, "h264-720+a140")
        let quality = FormatPlanner.suggestedPlan(for: info, mediaType: .video, preference: .quality, maxResolution: 1080)
        XCTAssertEqual(quality?.selector, "av1-1080+a140")
    }

    func testMultiLanguageAudioPrefersOriginalDefaultTrack() {
        let info = VideoInfo(
            id: "multi", title: "Multi-audio", uploader: "Uploader",
            formats: [
                format("160", ext: "mp4", height: 144, vcodec: "avc1.4D401E", size: 1_000_000),
                FormatInfo(
                    formatId: "140-0", formatNote: "Hindi, medium", ext: "m4a",
                    acodec: "mp4a.40.2", audioExt: "m4a", filesize: 18_100_000, abr: 129.4,
                    protocolName: "https", hasAudio: true, isAudioOnly: true
                ),
                FormatInfo(
                    formatId: "140-8", formatNote: "English (US) original (default), medium", ext: "m4a",
                    acodec: "mp4a.40.2", audioExt: "m4a", filesize: 18_120_000, abr: 129.4,
                    protocolName: "https", hasAudio: true, isAudioOnly: true
                ),
                FormatInfo(
                    formatId: "139-0", formatNote: "Hindi, low", ext: "m4a",
                    acodec: "mp4a.40.2", audioExt: "m4a", filesize: 6_800_000, abr: 48.7,
                    protocolName: "https", hasAudio: true, isAudioOnly: true
                ),
                FormatInfo(
                    formatId: "139-8", formatNote: "English (US) original (default), low", ext: "m4a",
                    acodec: "mp4a.40.2", audioExt: "m4a", filesize: 6_830_000, abr: 48.7,
                    protocolName: "https", hasAudio: true, isAudioOnly: true
                ),
            ]
        )
        XCTAssertEqual(FormatPlanner.bestAudioFormat(for: info)?.formatId, "140-8")
        let plans = FormatPlanner.audioPlans(for: info)
        XCTAssertEqual(plans.map(\.audioFormatId), ["140-8", "139-8", "140-0"])
        XCTAssertEqual(plans[0].title, "AAC · 129 kbps · English (US) (default)")
        XCTAssertEqual(plans[2].title, "AAC · 129 kbps · Hindi")
        let video = FormatPlanner.videoPlans(for: info, preference: .compatibility)
        XCTAssertEqual(video.first?.selector, "160+140-8")
    }

    func testAutoPlansForPlaylists() {
        let compat = FormatPlanner.autoPlan(mediaType: .video, preference: .compatibility, maxResolution: 1080)
        XCTAssertTrue(compat.isAuto)
        XCTAssertTrue(compat.isAdaptive)
        XCTAssertTrue(compat.selector.contains("bestvideo[height<=?1080][ext=mp4][vcodec^=avc1]+bestaudio[ext=m4a]"))
        XCTAssertTrue(compat.selector.hasSuffix("best[height<=?1080]"))
        XCTAssertTrue(compat.title.contains("1080p"))

        let quality = FormatPlanner.autoPlan(mediaType: .video, preference: .quality, maxResolution: 0)
        XCTAssertTrue(quality.selector.contains("[vcodec^=av01]+bestaudio[ext=m4a]"))
        XCTAssertFalse(quality.selector.contains("height<=?"))

        let audio = FormatPlanner.autoPlan(mediaType: .audio, preference: .compatibility, maxResolution: 1080)
        XCTAssertEqual(audio.selector, "bestaudio[ext=m4a]/bestaudio")
        XCTAssertEqual(audio.mediaType, .audio)
        XCTAssertFalse(audio.isAdaptive)
    }

    // MARK: Settings

    func testSettingsDefaultsFollowImbellisWherePractical() throws {
        let settings = ImbellisSettings()
        XCTAssertTrue(settings.ytdlpAutoUpdate)
        XCTAssertEqual(settings.ytdlpChannel, .nightly)
        XCTAssertEqual(settings.ytdlpUpdateInterval, .weekly)
        XCTAssertEqual(settings.concurrentFragments, 8)
        XCTAssertEqual(settings.maxConcurrentDownloads, 2)
        XCTAssertEqual(settings.clampedMaxConcurrentDownloads, 2)
        XCTAssertEqual(settings.subtitleLanguages, "en.*,.*-orig")
        XCTAssertEqual(settings.videoPreference, .compatibility)
        XCTAssertEqual(settings.maxResolution, 1080)

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(ImbellisSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }

    func testSettingsDecodeOlderPartialJSON() throws {
        let json = Data(#"{"concurrentFragments": 4, "ytdlpChannel": "stable"}"#.utf8)
        let settings = try JSONDecoder().decode(ImbellisSettings.self, from: json)
        XCTAssertEqual(settings.concurrentFragments, 4)
        XCTAssertEqual(settings.ytdlpChannel, .stable)
        XCTAssertEqual(settings.maxResolution, 1080)
        XCTAssertEqual(settings.maxConcurrentDownloads, 2)
        XCTAssertTrue(settings.ytdlpAutoUpdate)
    }

    func testPausedTaskIsResumableAndPersists() throws {
        let task = DownloadTask(
            url: "https://example.com/v", kind: .video, title: "Paused",
            state: .paused, stage: "Paused", progress: 0.4, downloadedBytes: 400,
            totalBytes: 1000, partialPaths: ["Imbellis/Video/video.mp4.part"]
        )
        XCTAssertFalse(task.isActive)
        XCTAssertFalse(task.isTerminal)
        let data = try JSONEncoder().encode(task)
        let decoded = try JSONDecoder().decode(DownloadTask.self, from: data)
        XCTAssertEqual(decoded.state, .paused)
        XCTAssertEqual(decoded.partialPaths, ["Imbellis/Video/video.mp4.part"])
    }

    func testHostOptionsIncludeOnlyEnabledCookies() {
        var settings = ImbellisSettings()
        var options = settings.hostOptions(cookiesPath: "/tmp/cookies.txt", archivePath: "/tmp/archive.txt")
        XCTAssertNil(options["cookiesPath"] as? String)
        XCTAssertEqual(options["archivePath"] as? String, "/tmp/archive.txt")
        settings.cookiesEnabled = true
        options = settings.hostOptions(cookiesPath: "/tmp/cookies.txt", archivePath: nil)
        XCTAssertEqual(options["cookiesPath"] as? String, "/tmp/cookies.txt")
    }

    // MARK: Display helpers

    func testDisplayFormatting() {
        XCTAssertEqual(DisplayFormat.duration(193), "3:13")
        XCTAssertEqual(DisplayFormat.duration(3600 + 62), "1:01:02")
        XCTAssertEqual(DisplayFormat.duration(nil), "")
        XCTAssertEqual(DisplayFormat.eta(42), "42s")
        XCTAssertEqual(DisplayFormat.eta(125), "2m 05s")
        XCTAssertEqual(DisplayFormat.eta(7200), "2h 00m")
        XCTAssertEqual(DisplayFormat.compactCount(1_500_000), "1.5M")
        XCTAssertEqual(DisplayFormat.folderName("  My/Playlist: 2026  "), "My Playlist 2026")
    }
}
