import Foundation
import ImbellisCore

/// Decoded event from imbellis_host.py. One permissive struct covers every event type.
struct HostEvent: Codable, Sendable {
    var type: String
    var requestId: String?
    var taskId: String?
    var phase: String?
    var message: String?
    var detail: String?
    var level: String?
    var kind: String?
    var video: VideoInfo?
    var playlist: PlaylistInfo?
    var version: String?
    var archive: String?
    var pythonVersion: String?
    var ytdlpLoaded: Bool?
    var sslVersion: String?
    var sslError: String?
    var ffmpegVersion: String?
    var jsRuntime: String?
    var machine: String?
    var status: String?
    var percent: Double?
    var downloadedBytes: Int64?
    var totalBytes: Int64?
    var speed: Double?
    var eta: Double?
    var fragmentIndex: Int?
    var fragmentCount: Int?
    var playlistIndex: Int?
    var playlistCount: Int?
    var title: String?
    var filename: String?
    var filePath: String?
    var files: [String]?
    var groups: [HostGroup]?
    var mediaType: String?
}

struct HostGroup: Codable, Sendable {
    var base: String
    var files: [String]
    var video: String?
    var audio: String?
    var sidecars: [String]?
}

enum BannerStyle: Sendable {
    case info
    case success
    case error
}

struct Banner: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
    let style: BannerStyle
}

/// Input for the configure sheet: either one analyzed video or a selected slice
/// of a playlist.
struct DownloadContext: Identifiable, Sendable {
    let id = UUID()
    let url: String
    let video: VideoInfo?
    let playlist: PlaylistInfo?
    let selectedPlaylistItems: [Int]

    static func video(_ info: VideoInfo, url: String) -> DownloadContext {
        DownloadContext(url: url, video: info, playlist: nil, selectedPlaylistItems: [])
    }

    static func playlist(_ info: PlaylistInfo, url: String, selectedItems: [Int]) -> DownloadContext {
        DownloadContext(url: url, video: nil, playlist: info, selectedPlaylistItems: selectedItems.sorted())
    }

    var isPlaylist: Bool { playlist != nil }
    var title: String { video?.title ?? playlist?.title ?? "Media" }
    var author: String { video?.author ?? playlist?.author ?? "Unknown" }
    var thumbnail: String {
        if let video { return video.thumbnail }
        if let playlist {
            return playlist.entries.first?.thumbnail ?? ""
        }
        return ""
    }
    var sourceInfo: VideoInfo? { video }
    var playlistInfo: PlaylistInfo? { playlist }
    var contextURL: String {
        if !url.isEmpty { return url }
        return video?.canonicalURL ?? playlist?.webpageUrl ?? ""
    }
}

struct BatchItem: Identifiable, Sendable {
    let id = UUID()
    let url: String
    let video: VideoInfo?
    let playlist: PlaylistInfo?

    var title: String {
        if let video { return video.title }
        if let playlist { return playlist.title }
        return url
    }

    var author: String {
        if let video { return video.author }
        if let playlist { return playlist.author }
        return ""
    }

    var thumbnailURL: URL? {
        let value = video?.thumbnail ?? playlist?.entries.first?.thumbnail ?? ""
        return URL(string: value)
    }

    var itemCount: Int {
        if playlist != nil { return playlist?.entries.count ?? 1 }
        return 1
    }

    var isPlaylist: Bool { playlist != nil }

    func suggestedPlan(mediaType: MediaType, settings: ImbellisSettings) -> DownloadPlan? {
        if let video {
            return FormatPlanner.suggestedPlan(for: video, mediaType: mediaType, settings: settings)
        }
        if playlist != nil {
            return FormatPlanner.autoPlan(
                mediaType: mediaType,
                preference: settings.videoPreference,
                maxResolution: settings.maxResolution
            )
        }
        return nil
    }
}

struct BatchAnalysis: Identifiable, Sendable {
    let id = UUID()
    let items: [BatchItem]
    let failures: [String]
}

enum HomeSheet: Identifiable {
    case playlist(PlaylistInfo, sourceURL: String)
    case configure(DownloadContext)
    case batch(BatchAnalysis)

    var id: String {
        switch self {
        case .playlist: return "playlist"
        case .configure(let ctx): return "configure-\(ctx.id.uuidString)"
        case .batch(let batch): return "batch-\(batch.id.uuidString)"
        }
    }
}

enum AnalysisState {
    case idle
    case loading(String)
    case video(VideoInfo)
    case playlist(PlaylistInfo)
    case batch(BatchAnalysis)
    case failed(String)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var video: VideoInfo? {
        if case .video(let info) = self { return info }
        return nil
    }

    var playlist: PlaylistInfo? {
        if case .playlist(let info) = self { return info }
        return nil
    }

    var batch: BatchAnalysis? {
        if case .batch(let batch) = self { return batch }
        return nil
    }
}

struct UpdateMetadata: Codable {
    var version: String
    var channel: String
    var installedAt: Date
    var sourceTag: String
}
