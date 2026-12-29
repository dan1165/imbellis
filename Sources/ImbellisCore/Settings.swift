import Foundation

public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "Follow system"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum YtdlpChannel: String, Codable, CaseIterable, Sendable {
    case stable
    case nightly

    public var displayName: String {
        switch self {
        case .stable: return "Stable"
        case .nightly: return "Nightly"
        }
    }

    public var releaseAPIURL: URL {
        switch self {
        case .stable:
            return URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!
        case .nightly:
            return URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp-nightly-builds/releases/latest")!
        }
    }
}

public enum YtdlpUpdateInterval: String, Codable, CaseIterable, Sendable {
    case daily
    case weekly
    case monthly

    public var displayName: String {
        switch self {
        case .daily: return "Every day"
        case .weekly: return "Every week"
        case .monthly: return "Every month"
        }
    }

    public var seconds: TimeInterval {
        switch self {
        case .daily: return 86_400
        case .weekly: return 86_400 * 7
        case .monthly: return 86_400 * 30
        }
    }
}

public enum VideoContainer: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case mp4
    case mkv

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto (best container)"
        case .mp4: return "MP4 — H.264/AAC compatible"
        case .mkv: return "MKV — copy streams, fastest"
        }
    }

    public var detail: String {
        switch self {
        case .auto: return "Merges MP4 + M4A to MP4 and WebM + Opus to WebM."
        case .mp4: return "Remuxes or transcodes to MP4 with H.264/AAC when needed. Slower for WebM/VP9 sources, but plays in Quick Look."
        case .mkv: return "Copies streams into MKV without re-encoding. Fast, but Quick Look cannot preview MKV."
        }
    }
}

public enum AudioOutputFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case m4a
    case mp3
    case flac
    case opus

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "Original (no conversion)"
        case .m4a: return "M4A — AAC"
        case .mp3: return "MP3"
        case .flac: return "FLAC — lossless"
        case .opus: return "Opus"
        }
    }
}

public enum ResolutionCap: Int, CaseIterable, Identifiable, Sendable {
    case highest = 0
    case p2160 = 2160
    case p1440 = 1440
    case p1080 = 1080
    case p720 = 720
    case p480 = 480
    case p360 = 360
    case p240 = 240

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .highest: return "Highest available"
        case .p2160: return "2160p (4K)"
        case .p1440: return "1440p"
        case .p1080: return "1080p"
        case .p720: return "720p"
        case .p480: return "480p"
        case .p360: return "360p"
        case .p240: return "240p"
        }
    }

    public var shortLabel: String {
        switch self {
        case .highest: return "Highest"
        case .p2160: return "2160p"
        case .p1440: return "1440p"
        case .p1080: return "1080p"
        case .p720: return "720p"
        case .p480: return "480p"
        case .p360: return "360p"
        case .p240: return "240p"
        }
    }
}

/// Every user-facing option. Defaults follow the original downloader feature set
/// where an iOS equivalent exists.
public struct ImbellisSettings: Codable, Equatable, Sendable {
    // Format selection
    public var videoPreference: VideoPreference = .compatibility
    public var maxResolution: Int = 1080
    public var concurrentFragments: Int = 8
    /// How many separate video/audio tasks may download at the same time.
    public var maxConcurrentDownloads: Int = 2

    // Extras
    public var writeSubtitles: Bool = false
    public var embedSubtitles: Bool = false
    public var keepSubtitleFiles: Bool = false
    public var autoSubtitles: Bool = false
    public var autoTranslatedSubtitles: Bool = false
    public var subtitleLanguages: String = "en.*,.*-orig"
    public var convertSubtitleFormat: String = "none"
    public var writeThumbnail: Bool = false
    public var embedThumbnail: Bool = false
    public var embedMetadata: Bool = true

    // FFmpeg post-processing
    public var videoContainer: VideoContainer = .auto
    public var audioFormat: AudioOutputFormat = .m4a
    public var audioQuality: String = "0"
    public var sponsorBlockEnabled: Bool = false
    public var sponsorBlockCategories: String = "default"

    // Playlist / output
    public var downloadPlaylist: Bool = true
    public var subdirectoryPlaylistTitle: Bool = true
    public var subdirectoryExtractor: Bool = false
    public var restrictFilenames: Bool = false
    public var playlistEnd: Int = 100

    // Network
    public var rateLimitEnabled: Bool = false
    public var maxRateKbps: String = "1000"
    public var proxyEnabled: Bool = false
    public var proxyURL: String = ""
    public var forceIPv4: Bool = false
    public var userAgentEnabled: Bool = false
    public var userAgent: String = ""
    public var cookiesEnabled: Bool = false
    public var cookieProfileID: UUID?
    public var useDownloadArchive: Bool = false

    // Behaviour
    public var debugLogging: Bool = false
    public var privateMode: Bool = false

    // yt-dlp updater (defaults follow Imbellis: nightly, auto-update on, weekly)
    public var ytdlpAutoUpdate: Bool = true
    public var ytdlpChannel: YtdlpChannel = .nightly
    public var ytdlpUpdateInterval: YtdlpUpdateInterval = .weekly

    // Appearance
    public var theme: ThemeMode = .system

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case videoPreference, maxResolution, concurrentFragments, maxConcurrentDownloads
        case writeSubtitles, embedSubtitles, keepSubtitleFiles, autoSubtitles, autoTranslatedSubtitles
        case subtitleLanguages, convertSubtitleFormat, writeThumbnail, embedThumbnail, embedMetadata
        case videoContainer, audioFormat, audioQuality, sponsorBlockEnabled, sponsorBlockCategories
        case downloadPlaylist, subdirectoryPlaylistTitle, subdirectoryExtractor, restrictFilenames, playlistEnd
        case rateLimitEnabled, maxRateKbps, proxyEnabled, proxyURL, forceIPv4, userAgentEnabled, userAgent
        case cookiesEnabled, cookieProfileID, useDownloadArchive
        case debugLogging, privateMode
        case ytdlpAutoUpdate, ytdlpChannel, ytdlpUpdateInterval
        case theme
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ImbellisSettings()
        videoPreference = try c.decodeIfPresent(VideoPreference.self, forKey: .videoPreference) ?? d.videoPreference
        maxResolution = try c.decodeIfPresent(Int.self, forKey: .maxResolution) ?? d.maxResolution
        concurrentFragments = try c.decodeIfPresent(Int.self, forKey: .concurrentFragments) ?? d.concurrentFragments
        maxConcurrentDownloads = max(1, min(4, try c.decodeIfPresent(Int.self, forKey: .maxConcurrentDownloads) ?? d.maxConcurrentDownloads))
        writeSubtitles = try c.decodeIfPresent(Bool.self, forKey: .writeSubtitles) ?? d.writeSubtitles
        embedSubtitles = try c.decodeIfPresent(Bool.self, forKey: .embedSubtitles) ?? d.embedSubtitles
        keepSubtitleFiles = try c.decodeIfPresent(Bool.self, forKey: .keepSubtitleFiles) ?? d.keepSubtitleFiles
        autoSubtitles = try c.decodeIfPresent(Bool.self, forKey: .autoSubtitles) ?? d.autoSubtitles
        autoTranslatedSubtitles = try c.decodeIfPresent(Bool.self, forKey: .autoTranslatedSubtitles) ?? d.autoTranslatedSubtitles
        subtitleLanguages = try c.decodeIfPresent(String.self, forKey: .subtitleLanguages) ?? d.subtitleLanguages
        convertSubtitleFormat = try c.decodeIfPresent(String.self, forKey: .convertSubtitleFormat) ?? d.convertSubtitleFormat
        writeThumbnail = try c.decodeIfPresent(Bool.self, forKey: .writeThumbnail) ?? d.writeThumbnail
        embedThumbnail = try c.decodeIfPresent(Bool.self, forKey: .embedThumbnail) ?? d.embedThumbnail
        embedMetadata = try c.decodeIfPresent(Bool.self, forKey: .embedMetadata) ?? d.embedMetadata
        videoContainer = try c.decodeIfPresent(VideoContainer.self, forKey: .videoContainer) ?? d.videoContainer
        audioFormat = try c.decodeIfPresent(AudioOutputFormat.self, forKey: .audioFormat) ?? d.audioFormat
        audioQuality = try c.decodeIfPresent(String.self, forKey: .audioQuality) ?? d.audioQuality
        sponsorBlockEnabled = try c.decodeIfPresent(Bool.self, forKey: .sponsorBlockEnabled) ?? d.sponsorBlockEnabled
        sponsorBlockCategories = try c.decodeIfPresent(String.self, forKey: .sponsorBlockCategories) ?? d.sponsorBlockCategories
        downloadPlaylist = try c.decodeIfPresent(Bool.self, forKey: .downloadPlaylist) ?? d.downloadPlaylist
        subdirectoryPlaylistTitle = try c.decodeIfPresent(Bool.self, forKey: .subdirectoryPlaylistTitle) ?? d.subdirectoryPlaylistTitle
        subdirectoryExtractor = try c.decodeIfPresent(Bool.self, forKey: .subdirectoryExtractor) ?? d.subdirectoryExtractor
        restrictFilenames = try c.decodeIfPresent(Bool.self, forKey: .restrictFilenames) ?? d.restrictFilenames
        playlistEnd = try c.decodeIfPresent(Int.self, forKey: .playlistEnd) ?? d.playlistEnd
        rateLimitEnabled = try c.decodeIfPresent(Bool.self, forKey: .rateLimitEnabled) ?? d.rateLimitEnabled
        maxRateKbps = try c.decodeIfPresent(String.self, forKey: .maxRateKbps) ?? d.maxRateKbps
        proxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .proxyEnabled) ?? d.proxyEnabled
        proxyURL = try c.decodeIfPresent(String.self, forKey: .proxyURL) ?? d.proxyURL
        forceIPv4 = try c.decodeIfPresent(Bool.self, forKey: .forceIPv4) ?? d.forceIPv4
        userAgentEnabled = try c.decodeIfPresent(Bool.self, forKey: .userAgentEnabled) ?? d.userAgentEnabled
        userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent) ?? d.userAgent
        cookiesEnabled = try c.decodeIfPresent(Bool.self, forKey: .cookiesEnabled) ?? d.cookiesEnabled
        cookieProfileID = try c.decodeIfPresent(UUID.self, forKey: .cookieProfileID)
        useDownloadArchive = try c.decodeIfPresent(Bool.self, forKey: .useDownloadArchive) ?? d.useDownloadArchive
        debugLogging = try c.decodeIfPresent(Bool.self, forKey: .debugLogging) ?? d.debugLogging
        privateMode = try c.decodeIfPresent(Bool.self, forKey: .privateMode) ?? d.privateMode
        ytdlpAutoUpdate = try c.decodeIfPresent(Bool.self, forKey: .ytdlpAutoUpdate) ?? d.ytdlpAutoUpdate
        ytdlpChannel = try c.decodeIfPresent(YtdlpChannel.self, forKey: .ytdlpChannel) ?? d.ytdlpChannel
        ytdlpUpdateInterval = try c.decodeIfPresent(YtdlpUpdateInterval.self, forKey: .ytdlpUpdateInterval) ?? d.ytdlpUpdateInterval
        theme = try c.decodeIfPresent(ThemeMode.self, forKey: .theme) ?? d.theme
    }

    public var resolution: ResolutionCap {
        get { ResolutionCap(rawValue: maxResolution) ?? .highest }
        set { maxResolution = newValue.rawValue }
    }

    public var clampedMaxConcurrentDownloads: Int {
        get { max(1, min(4, maxConcurrentDownloads)) }
        set { maxConcurrentDownloads = max(1, min(4, newValue)) }
    }

    /// Options dictionary sent to imbellis_host.py.
    public func hostOptions(cookiesPath: String?, archivePath: String?) -> [String: Any] {
        var o: [String: Any] = [:]
        o["debug"] = debugLogging
        o["cookiesEnabled"] = cookiesEnabled
        o["restrictFilenames"] = restrictFilenames
        o["concurrentFragments"] = concurrentFragments
        o["rateLimitEnabled"] = rateLimitEnabled
        o["maxRateKbps"] = maxRateKbps
        o["proxyEnabled"] = proxyEnabled
        o["proxyURL"] = proxyURL
        o["forceIPv4"] = forceIPv4
        o["userAgentEnabled"] = userAgentEnabled
        o["userAgent"] = userAgent
        o["useDownloadArchive"] = useDownloadArchive
        o["writeSubtitles"] = writeSubtitles
        o["embedSubtitles"] = embedSubtitles
        o["keepSubtitleFiles"] = keepSubtitleFiles
        o["autoSubtitles"] = autoSubtitles
        o["autoTranslatedSubtitles"] = autoTranslatedSubtitles
        o["subtitleLanguages"] = subtitleLanguages
        o["convertSubtitleFormat"] = convertSubtitleFormat
        o["writeThumbnail"] = writeThumbnail
        o["embedThumbnail"] = embedThumbnail
        o["embedMetadata"] = embedMetadata
        o["videoContainer"] = videoContainer.rawValue
        o["audioFormat"] = audioFormat.rawValue
        o["audioQuality"] = audioQuality
        o["sponsorBlockEnabled"] = sponsorBlockEnabled
        o["sponsorBlockCategories"] = sponsorBlockCategories
        o["playlistEnd"] = max(1, min(playlistEnd, 500))
        if let cookiesPath, cookiesEnabled { o["cookiesPath"] = cookiesPath }
        if let archivePath { o["archivePath"] = archivePath }
        return o
    }
}
