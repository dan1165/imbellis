import Foundation
@preconcurrency import AVFoundation
import ImbellisCore

enum MergeError: LocalizedError {
    case missingInput
    case missingTrack(String)
    case unusableDuration
    case exportSessionUnavailable
    case exportFailed(String)
    case emptyOutput

    var errorDescription: String? {
        switch self {
        case .missingInput:
            return "One of the downloaded streams is missing, so the video could not be merged."
        case .missingTrack(let kind):
            return "The downloaded file has no \(kind) track. Pick another format."
        case .unusableDuration:
            return "The downloaded stream has an invalid duration."
        case .exportSessionUnavailable:
            return "iOS could not create an export session for these streams."
        case .exportFailed(let reason):
            return "On-device merge failed: \(reason). This usually means the selected codec is not supported by AVFoundation; try an H.264 + AAC format."
        case .emptyOutput:
            return "The merge finished without producing a playable file."
        }
    }
}

struct MergeResult {
    let outputURL: URL
    let movedSidecars: [URL]
}

/// Muxes a separate video-only MP4 stream and an M4A/AAC audio stream into one
/// MP4 using AVFoundation passthrough (no re-encode, no FFmpeg). This is the
/// native replacement for yt-dlp's FFmpegMerger post-processor on iOS.
enum AVMerger {
    static func merge(videoURL: URL, audioURL: URL, base: URL, sidecars: [URL]) async throws -> MergeResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: videoURL.path), fm.fileExists(atPath: audioURL.path) else {
            throw MergeError.missingInput
        }

        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let sourceVideo = videoTracks.first else { throw MergeError.missingTrack("video") }
        guard let sourceAudio = audioTracks.first else { throw MergeError.missingTrack("audio") }

        let videoDuration = try await videoAsset.load(.duration)
        let audioDuration = try await audioAsset.load(.duration)
        guard videoDuration.isValid, videoDuration.seconds > 0, !videoDuration.isIndefinite else {
            throw MergeError.unusableDuration
        }

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw MergeError.exportSessionUnavailable
        }
        try videoTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: videoDuration), of: sourceVideo, at: .zero
        )
        videoTrack.preferredTransform = try await sourceVideo.load(.preferredTransform)

        guard let audioTrack = composition.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw MergeError.exportSessionUnavailable
        }
        let usableAudioDuration: CMTime
        if audioDuration.isValid, audioDuration.seconds > 0, !audioDuration.isIndefinite {
            usableAudioDuration = CMTimeMinimum(audioDuration, videoDuration)
        } else {
            usableAudioDuration = videoDuration
        }
        try audioTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: usableAudioDuration), of: sourceAudio, at: .zero
        )

        let outputURL = Paths.uniqueURL(base.appendingPathExtension("mp4"))
        try? fm.removeItem(at: outputURL)

        guard let export = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetPassthrough
        ) else {
            throw MergeError.exportSessionUnavailable
        }
        export.outputURL = outputURL
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = false

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously {
                continuation.resume()
            }
        }

        switch export.status {
        case .completed:
            break
        case .cancelled:
            try? fm.removeItem(at: outputURL)
            throw CancellationError()
        default:
            let reason = export.error?.localizedDescription ?? "AVFoundation export failed"
            try? fm.removeItem(at: outputURL)
            throw MergeError.exportFailed(reason)
        }

        guard fm.fileExists(atPath: outputURL.path), Paths.fileSize(outputURL) > 0 else {
            try? fm.removeItem(at: outputURL)
            throw MergeError.emptyOutput
        }

        // yt-dlp writes subtitles and thumbnails next to the download using the
        // overall title (`Title [id].en.vtt`, `Title [id].webp`), even when the
        // media itself arrives as `.f137.mp4` + `.f140.m4a`. Move those sidecars
        // onto the final output's stem (`Title [id] (2).en.vtt`).
        let moved = moveSidecars(sidecars, base: base, outputURL: outputURL)
        return MergeResult(outputURL: outputURL, movedSidecars: moved)
    }

    static func moveSidecars(_ sidecars: [URL], base: URL, outputURL: URL) -> [URL] {
        let fm = FileManager.default
        let finalStem = outputURL.deletingPathExtension().lastPathComponent
        let prefix = base.lastPathComponent + "."
        var moved: [URL] = []
        for sidecar in sidecars {
            let name = sidecar.lastPathComponent
            guard fm.fileExists(atPath: sidecar.path), name.hasPrefix(prefix) else { continue }
            let suffix = String(name.dropFirst(prefix.count))
            guard !suffix.isEmpty else { continue }
            let target = outputURL.deletingLastPathComponent().appendingPathComponent(finalStem + "." + suffix)
            let uniqueTarget = Paths.uniqueURL(target)
            do {
                try fm.moveItem(at: sidecar, to: uniqueTarget)
                moved.append(uniqueTarget)
            } catch {
                // Keep going: sidecars are optional, the main output is already valid.
            }
        }
        return moved
    }
}
