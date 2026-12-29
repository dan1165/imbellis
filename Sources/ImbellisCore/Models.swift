import Foundation

// MARK: - Media models (decoded from imbellis_host.py)

public enum MediaType: String, Codable, CaseIterable, Sendable {
    case video
    case audio
}

public enum VideoPreference: String, Codable, CaseIterable, Sendable {
    /// Prefer H.264/AAC MP4, which plays on every iPhone.
    case compatibility
    /// Prefer AV1 when a site offers it (playback needs a recent device).
    case quality
}

public struct FormatInfo: Codable, Hashable, Identifiable, Sendable {
    public var formatId: String
    public var formatNote: String
    public var ext: String
    public var width: Double?
    public var height: Double?
    public var fps: Double?
    public var vcodec: String
    public var acodec: String
    public var videoExt: String
    public var audioExt: String
    public var resolution: String
    public var format: String
    public var filesize: Double?
    public var filesizeApprox: Double?
    public var tbr: Double?
    public var vbr: Double?
    public var abr: Double?
    public var asr: Double?
    public var protocolName: String
    public var dynamicRange: String
    public var hasVideo: Bool
    public var hasAudio: Bool
    public var isProgressive: Bool
    public var isVideoOnly: Bool
    public var isAudioOnly: Bool

    public var id: String { formatId }

    enum CodingKeys: String, CodingKey {
        case formatId, formatNote, ext, width, height, fps, vcodec, acodec
        case videoExt, audioExt, resolution, format, filesize, filesizeApprox
        case tbr, vbr, abr, asr
        case protocolName = "protocol"
        case dynamicRange, hasVideo, hasAudio, isProgressive, isVideoOnly, isAudioOnly
    }

    public init(
        formatId: String, formatNote: String = "", ext: String = "", width: Double? = nil,
        height: Double? = nil, fps: Double? = nil, vcodec: String = "", acodec: String = "",
        videoExt: String = "", audioExt: String = "", resolution: String = "", format: String = "",
        filesize: Double? = nil, filesizeApprox: Double? = nil, tbr: Double? = nil,
        vbr: Double? = nil, abr: Double? = nil, asr: Double? = nil, protocolName: String = "",
        dynamicRange: String = "", hasVideo: Bool = false, hasAudio: Bool = false,
        isProgressive: Bool = false, isVideoOnly: Bool = false, isAudioOnly: Bool = false
    ) {
        self.formatId = formatId
        self.formatNote = formatNote
        self.ext = ext
        self.width = width
        self.height = height
        self.fps = fps
        self.vcodec = vcodec
        self.acodec = acodec
        self.videoExt = videoExt
        self.audioExt = audioExt
        self.resolution = resolution
        self.format = format
        self.filesize = filesize
        self.filesizeApprox = filesizeApprox
        self.tbr = tbr
        self.vbr = vbr
        self.abr = abr
        self.asr = asr
        self.protocolName = protocolName
        self.dynamicRange = dynamicRange
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
        self.isProgressive = isProgressive
        self.isVideoOnly = isVideoOnly
        self.isAudioOnly = isAudioOnly
    }

    /// Known or estimated size in bytes, if yt-dlp reported one.
    public var byteSize: Int64? {
        if let filesize, filesize > 0 { return Int64(filesize) }
        if let filesizeApprox, filesizeApprox > 0 { return Int64(filesizeApprox) }
        return nil
    }

    public var isEstimatedSize: Bool {
        !(filesize ?? 0 > 0) && (filesizeApprox ?? 0 > 0)
    }
}

public struct VideoInfo: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var fulltitle: String
    public var description: String
    public var thumbnail: String
    public var uploader: String
    public var uploaderId: String
    public var duration: Double?
    public var viewCount: Double?
    public var likeCount: Double?
    public var uploadDate: String
    public var webpageUrl: String
    public var originalUrl: String
    public var extractor: String
    public var extractorKey: String
    public var playlist: String
    public var playlistIndex: Double?
    public var liveStatus: String
    public var formats: [FormatInfo]

    public init(
        id: String, title: String, fulltitle: String = "", description: String = "",
        thumbnail: String = "", uploader: String = "", uploaderId: String = "",
        duration: Double? = nil, viewCount: Double? = nil, likeCount: Double? = nil,
        uploadDate: String = "", webpageUrl: String = "", originalUrl: String = "",
        extractor: String = "", extractorKey: String = "", playlist: String = "",
        playlistIndex: Double? = nil, liveStatus: String = "", formats: [FormatInfo] = []
    ) {
        self.id = id
        self.title = title
        self.fulltitle = fulltitle
        self.description = description
        self.thumbnail = thumbnail
        self.uploader = uploader
        self.uploaderId = uploaderId
        self.duration = duration
        self.viewCount = viewCount
        self.likeCount = likeCount
        self.uploadDate = uploadDate
        self.webpageUrl = webpageUrl
        self.originalUrl = originalUrl
        self.extractor = extractor
        self.extractorKey = extractorKey
        self.playlist = playlist
        self.playlistIndex = playlistIndex
        self.liveStatus = liveStatus
        self.formats = formats
    }

    public var author: String {
        let u = uploader.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.isEmpty { return u }
        let c = extractor.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? "Unknown" : c
    }

    public var canonicalURL: String {
        if !webpageUrl.isEmpty { return webpageUrl }
        if !originalUrl.isEmpty { return originalUrl }
        return ""
    }

    public var extractorLabel: String {
        let key = extractorKey.isEmpty ? extractor : extractorKey
        return key.isEmpty ? "Media" : key
    }

    public var thumbnailURL: URL? {
        URL(string: thumbnail)
    }
}

public struct PlaylistEntryInfo: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var uploader: String
    public var duration: Double?
    public var thumbnail: String

    public init(
        id: String, title: String, url: String, uploader: String = "",
        duration: Double? = nil, thumbnail: String = ""
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.uploader = uploader
        self.duration = duration
        self.thumbnail = thumbnail
    }

    public var thumbnailURL: URL? { URL(string: thumbnail) }
    public var author: String { uploader.isEmpty ? "Unknown" : uploader }
}

public struct PlaylistInfo: Codable, Hashable, Sendable {
    public var title: String
    public var uploader: String
    public var webpageUrl: String
    public var extractorKey: String
    public var playlistCount: Int
    public var entries: [PlaylistEntryInfo]

    public init(
        title: String, uploader: String = "", webpageUrl: String = "",
        extractorKey: String = "", playlistCount: Int? = nil, entries: [PlaylistEntryInfo] = []
    ) {
        self.title = title
        self.uploader = uploader
        self.webpageUrl = webpageUrl
        self.extractorKey = extractorKey
        self.playlistCount = playlistCount ?? entries.count
        self.entries = entries
    }

    public var author: String { uploader.isEmpty ? "Playlist" : uploader }

    public var isTruncated: Bool { playlistCount > entries.count }
}

/// Payload of a successful `analyze` result event.
public struct AnalysisPayload: Codable, Sendable {
    public var kind: String
    public var video: VideoInfo?
    public var playlist: PlaylistInfo?

    public init(kind: String, video: VideoInfo? = nil, playlist: PlaylistInfo? = nil) {
        self.kind = kind
        self.video = video
        self.playlist = playlist
    }
}

// MARK: - Library / task models

public struct DownloadedFile: Codable, Hashable, Identifiable, Sendable {
    /// Path relative to the app's Documents directory so it survives container moves.
    public var relativePath: String
    public var byteSize: Int64

    public var id: String { relativePath }

    public init(relativePath: String, byteSize: Int64 = 0) {
        self.relativePath = relativePath
        self.byteSize = byteSize
    }

    public var fileName: String { (relativePath as NSString).lastPathComponent }
}

public struct DownloadTask: Codable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        case queued
        case downloading
        case merging
        case paused
        case completed
        case failed
        case canceled
    }

    public enum Kind: String, Codable, Sendable {
        case video
        case audio
        case playlist
        case command
    }

    public var id: UUID
    public var url: String
    public var kind: Kind
    public var title: String
    public var author: String
    public var thumbnail: String
    public var extractor: String
    public var sourceInfo: VideoInfo?
    public var playlistInfo: PlaylistInfo?
    public var plan: DownloadPlan?
    public var playlistItems: String
    public var mediaType: MediaType
    public var state: State
    public var stage: String
    public var progress: Double
    public var downloadedBytes: Int64
    public var totalBytes: Int64?
    public var speedBytesPerSecond: Double?
    public var etaSeconds: Double?
    public var errorMessage: String?
    public var files: [DownloadedFile]
    /// Document-relative output/part paths touched by this task, used to keep
    /// pause/resume and cancel cleanup scoped to the owning task.
    public var partialPaths: [String]?
    public var logs: [String]
    public var createdAt: Date
    public var finishedAt: Date?
    public var templateName: String?
    public var templateText: String?
    public var downloadSettings: ImbellisSettings?
    public var privateMode: Bool
    public var subdirectoryExtractor: Bool
    public var playlistTitle: String?
    /// When a playlist is queued as individual item tasks, each item uses this
    /// folder name under the media directory (if playlist subfolders are on).
    public var playlistFolder: String?

    public init(
        id: UUID = UUID(), url: String, kind: Kind, title: String, author: String = "",
        thumbnail: String = "", extractor: String = "", sourceInfo: VideoInfo? = nil,
        playlistInfo: PlaylistInfo? = nil, plan: DownloadPlan? = nil, playlistItems: String = "",
        mediaType: MediaType = .video, state: State = .queued, stage: String = "Waiting",
        progress: Double = 0, downloadedBytes: Int64 = 0, totalBytes: Int64? = nil,
        speedBytesPerSecond: Double? = nil, etaSeconds: Double? = nil, errorMessage: String? = nil,
        files: [DownloadedFile] = [], partialPaths: [String]? = nil, logs: [String] = [],
        createdAt: Date = Date(), finishedAt: Date? = nil, templateName: String? = nil,
        templateText: String? = nil, downloadSettings: ImbellisSettings? = nil,
        privateMode: Bool = false, subdirectoryExtractor: Bool = false,
        playlistTitle: String? = nil, playlistFolder: String? = nil
    ) {
        self.id = id
        self.url = url
        self.kind = kind
        self.title = title
        self.author = author
        self.thumbnail = thumbnail
        self.extractor = extractor
        self.sourceInfo = sourceInfo
        self.playlistInfo = playlistInfo
        self.plan = plan
        self.playlistItems = playlistItems
        self.mediaType = mediaType
        self.state = state
        self.stage = stage
        self.progress = progress
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.speedBytesPerSecond = speedBytesPerSecond
        self.etaSeconds = etaSeconds
        self.errorMessage = errorMessage
        self.files = files
        self.partialPaths = partialPaths
        self.logs = logs
        self.createdAt = createdAt
        self.finishedAt = finishedAt
        self.templateName = templateName
        self.templateText = templateText
        self.downloadSettings = downloadSettings
        self.privateMode = privateMode
        self.subdirectoryExtractor = subdirectoryExtractor
        self.playlistTitle = playlistTitle
        self.playlistFolder = playlistFolder
    }

    public var isActive: Bool { state == .downloading || state == .merging }
    public var isTerminal: Bool { state == .completed || state == .failed || state == .canceled }
    public var thumbnailURL: URL? { URL(string: thumbnail) }
    public var displayAuthor: String { author.isEmpty ? "Unknown" : author }
}

public struct LibraryEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var sourceURL: String
    public var thumbnail: String
    public var relativePath: String
    public var extractor: String
    public var mediaType: MediaType
    public var byteSize: Int64
    public var duration: Double?
    public var createdAt: Date

    public init(
        id: UUID = UUID(), title: String, author: String, sourceURL: String, thumbnail: String,
        relativePath: String, extractor: String, mediaType: MediaType, byteSize: Int64 = 0,
        duration: Double? = nil, createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.sourceURL = sourceURL
        self.thumbnail = thumbnail
        self.relativePath = relativePath
        self.extractor = extractor
        self.mediaType = mediaType
        self.byteSize = byteSize
        self.duration = duration
        self.createdAt = createdAt
    }

    public var thumbnailURL: URL? { URL(string: thumbnail) }
    public var fileName: String { (relativePath as NSString).lastPathComponent }
    public var fileExtension: String { (relativePath as NSString).pathExtension.lowercased() }
    public var authorLabel: String { author.isEmpty ? "Unknown" : author }
}

public struct CommandTemplate: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var template: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, template: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.template = template
        self.createdAt = createdAt
    }

    public static let shortcuts: [String] = [
        "--no-mtime",
        "--write-thumbnail",
        "--write-subs",
        "--sub-langs \"en.*,.*-orig\"",
        "--write-auto-subs",
        "--restrict-filenames",
        "--no-playlist",
        "--playlist-items 1-10",
        "-f \"best[ext=mp4]/best\"",
        "-f \"bestaudio[ext=m4a]/bestaudio\"",
        "--parse-metadata \"sample:%(title)s\"",
        "--download-archive archive.txt",
        "--embed-metadata",
        "--remux-video mkv",
        "--proxy \"http://127.0.0.1:8080\"",
        "--force-ipv4",
        "-N 16",
        "-S \"res:1080,ext:mp4\"",
    ]

    public static let starterTemplates: [CommandTemplate] = [
        CommandTemplate(
            name: "MP4 (single file)",
            template: "-f \"best[ext=mp4]/best\" --no-mtime"
        ),
        CommandTemplate(
            name: "Audio (M4A)",
            template: "-f \"bestaudio[ext=m4a]/bestaudio\" --no-mtime"
        ),
    ]
}

public struct CookieProfile: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var loginURL: String
    /// File name inside Application Support/Cookies.
    public var fileName: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), name: String, loginURL: String = "", fileName: String,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.loginURL = loginURL
        self.fileName = fileName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
