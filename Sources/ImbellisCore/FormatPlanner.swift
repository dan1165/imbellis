import Foundation

/// A concrete way to download an item. It is either a single yt-dlp format, an
/// explicit video+audio pair (merged by the in-process FFmpeg library), or an
/// automatic selector used for playlist items (whose formats are not fetched
/// one by one before download).
public struct DownloadPlan: Codable, Hashable, Identifiable, Sendable {
    public var selector: String
    public var title: String
    public var detail: String
    public var mediaType: MediaType
    public var ext: String
    public var height: Int?
    public var fps: Double?
    public var videoFormatId: String?
    public var audioFormatId: String?
    public var isAdaptive: Bool
    public var sizeBytes: Int64?
    public var isEstimatedSize: Bool
    public var codecLabel: String
    public var badge: String
    public var isProgressive: Bool
    public var isAuto: Bool
    public var isSuggested: Bool = false
    public var sortHeight: Int

    public var id: String {
        "\(mediaType.rawValue)|\(selector)|\(videoFormatId ?? "")|\(audioFormatId ?? "")|\(isAuto ? "auto" : "fixed")"
    }

    /// Formats Quick Look / AVPlayer can normally preview on iOS. WebM and MKV
    /// outputs are valid downloads but need an external player.
    public var isPlayableInQuickLook: Bool {
        ["mp4", "m4v", "mov", "m4a", "mp3", "aac", "wav"].contains(ext.lowercased())
    }

    public init(
        selector: String, title: String, detail: String, mediaType: MediaType, ext: String,
        height: Int? = nil, fps: Double? = nil, videoFormatId: String? = nil,
        audioFormatId: String? = nil, isAdaptive: Bool = false, sizeBytes: Int64? = nil,
        isEstimatedSize: Bool = false, codecLabel: String = "", badge: String = "",
        isProgressive: Bool = false, isAuto: Bool = false, isSuggested: Bool = false
    ) {
        self.selector = selector
        self.title = title
        self.detail = detail
        self.mediaType = mediaType
        self.ext = ext
        self.height = height
        self.fps = fps
        self.videoFormatId = videoFormatId
        self.audioFormatId = audioFormatId
        self.isAdaptive = isAdaptive
        self.sizeBytes = sizeBytes
        self.isEstimatedSize = isEstimatedSize
        self.codecLabel = codecLabel
        self.badge = badge
        self.isProgressive = isProgressive
        self.isAuto = isAuto
        self.isSuggested = isSuggested
        self.sortHeight = height ?? 0
    }

    /// Host-side keys use `videoFormatID` / `audioFormatID`.
    public func hostDictionary() -> [String: Any] {
        var d: [String: Any] = [
            "selector": selector,
            "mediaType": mediaType.rawValue,
            "isAdaptive": isAdaptive,
            "isAuto": isAuto,
            "ext": ext,
        ]
        if let videoFormatId { d["videoFormatID"] = videoFormatId }
        if let audioFormatId { d["audioFormatID"] = audioFormatId }
        return d
    }
}

public enum FormatPlanner {
    public enum CodecFamily: String, Sendable {
        case h264
        case av1
        case hevc

        public var label: String {
            switch self {
            case .h264: return "H.264"
            case .av1: return "AV1"
            case .hevc: return "HEVC"
            }
        }
    }

    // MARK: Codec helpers

    public static func codecFamily(_ raw: String) -> CodecFamily? {
        let lower = raw.lowercased()
        if lower.hasPrefix("avc1") || lower.hasPrefix("avc3") || lower.hasPrefix("h264") { return .h264 }
        if lower.hasPrefix("av01") || lower.hasPrefix("av1") { return .av1 }
        if lower.hasPrefix("hvc1") || lower.hasPrefix("hev1") || lower.hasPrefix("hevc") { return .hevc }
        return nil
    }

    public static func videoCodecLabel(_ raw: String) -> String {
        if let family = codecFamily(raw) { return family.label }
        let lower = raw.lowercased()
        if lower.hasPrefix("vp09") || lower.hasPrefix("vp9") { return "VP9" }
        if lower.hasPrefix("vp8") { return "VP8" }
        if lower.isEmpty || lower == "none" { return "Video" }
        return String(raw.split(separator: ".").first ?? Substring(raw)).uppercased()
    }

    public static func audioCodecLabel(_ format: FormatInfo) -> String {
        let lower = format.acodec.lowercased()
        if lower.hasPrefix("mp4a") || format.ext == "m4a" || format.audioExt == "m4a" { return "AAC" }
        if lower.hasPrefix("opus") || format.ext == "webm" || format.audioExt == "webm" { return "Opus" }
        if lower.hasPrefix("vorbis") { return "Vorbis" }
        if lower.hasPrefix("mp3") || format.ext == "mp3" { return "MP3" }
        if lower.hasPrefix("flac") || format.ext == "flac" { return "FLAC" }
        if lower.hasPrefix("ac-3") || lower.hasPrefix("ec-3") { return "Dolby" }
        return "Audio"
    }

    private static func isHTTP(_ format: FormatInfo) -> Bool {
        let lower = format.protocolName.lowercased()
        return lower.isEmpty || lower.contains("http")
    }

    public static func heightLabel(_ height: Int, fps: Double? = nil) -> String {
        let base: String
        switch height {
        case 4320...: base = "8K"
        case 2160..<4320: base = "4K"
        case 1440..<2160: base = "1440p"
        case 1080..<1440: base = "1080p"
        case 720..<1080: base = "720p"
        case 480..<720: base = "480p"
        case 360..<480: base = "360p"
        case 240..<360: base = "240p"
        case 144..<240: base = "144p"
        default: base = "\(height)p"
        }
        if let fps, fps >= 50 { return base + "\(Int(fps.rounded()))" }
        return base
    }

    // MARK: Audio formats

    private static func audioCandidates(for info: VideoInfo) -> [FormatInfo] {
        info.formats.filter { $0.hasAudio && !$0.hasVideo && isHTTP($0) && !$0.formatId.isEmpty }
    }

    private static func isM4A(_ format: FormatInfo) -> Bool {
        format.ext.lowercased() == "m4a" || format.audioExt.lowercased() == "m4a"
            || format.acodec.lowercased().hasPrefix("mp4a")
    }

    public static func bestAudioFormat(for info: VideoInfo, allowingNonM4A: Bool = false) -> FormatInfo? {
        let candidates = audioCandidates(for: info)
        let m4a = preferNonDRC(candidates.filter(isM4A))
        if let best = m4a.sorted(by: audioBetter).first { return best }
        guard allowingNonM4A else { return nil }
        return preferNonDRC(candidates).sorted(by: audioBetter).first
    }

    /// Best audio stream to pair with a video stream of the given container.
    /// MP4 video prefers M4A/AAC; WebM video prefers WebM/Opus so FFmpeg can
    /// mux without a container change. Falls back to the best audio overall.
    public static func bestAudioFormat(for info: VideoInfo, preferringVideoExt videoExt: String) -> FormatInfo? {
        let candidates = preferNonDRC(audioCandidates(for: info))
        if videoExt.lowercased() == "webm" {
            let webm = candidates.filter {
                $0.ext.lowercased() == "webm" || $0.audioExt.lowercased() == "webm"
                    || $0.acodec.lowercased().hasPrefix("opus") || $0.acodec.lowercased().hasPrefix("vorbis")
            }
            if let best = webm.sorted(by: audioBetter).first { return best }
        }
        if let m4a = bestAudioFormat(for: info, allowingNonM4A: false) {
            return m4a
        }
        return candidates.sorted(by: audioBetter).first
    }

    private static func preferNonDRC(_ formats: [FormatInfo]) -> [FormatInfo] {
        let clean = formats.filter { !$0.formatId.lowercased().contains("-drc") }
        return clean.isEmpty ? formats : clean
    }

    /// True when yt-dlp marked this stream as the original/default audio track
    /// (YouTube multi-language videos label tracks like "English (US) original
    /// (default), medium").
    public static func isDefaultAudioTrack(_ format: FormatInfo) -> Bool {
        let note = format.formatNote.lowercased()
        return note.contains("original") || note.contains("default")
    }

    /// "English (US) original (default), medium" -> "English (US)";
    /// "medium" / "low" -> "" (no language information).
    public static func audioLanguageLabel(_ format: FormatInfo) -> String {
        var part = format.formatNote.split(separator: ",", maxSplits: 1).first.map(String.init) ?? format.formatNote
        for token in ["original", "(default)", "default"] {
            part = part.replacingOccurrences(of: token, with: "", options: .caseInsensitive)
        }
        part = part.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = part.lowercased()
        if lower.isEmpty || ["low", "medium", "high", "ultralow", "ultra low", "drc", "none"].contains(lower) {
            return ""
        }
        return part
    }

    private static func audioBetter(_ a: FormatInfo, _ b: FormatInfo) -> Bool {
        let defaultA = isDefaultAudioTrack(a)
        let defaultB = isDefaultAudioTrack(b)
        if defaultA != defaultB { return defaultA }
        let abrA = a.abr ?? a.tbr ?? 0
        let abrB = b.abr ?? b.tbr ?? 0
        if abrA != abrB { return abrA > abrB }
        let m4aA = isM4A(a)
        let m4aB = isM4A(b)
        if m4aA != m4aB { return m4aA }
        let sizeA = a.byteSize ?? 0
        let sizeB = b.byteSize ?? 0
        if sizeA != sizeB { return sizeA > sizeB }
        return a.formatId < b.formatId
    }

    public static func audioPlans(for info: VideoInfo) -> [DownloadPlan] {
        let candidates = audioCandidates(for: info)
        let m4a = preferNonDRC(candidates.filter(isM4A)).sorted(by: audioBetter)
        let hasDefault = m4a.contains(where: isDefaultAudioTrack)

        var result: [DownloadPlan] = []
        var seenKeys = Set<String>()
        for f in m4a {
            let label = audioCodecLabel(f)
            let bitrate = f.abr ?? f.tbr
            let bitrateInt = Int((bitrate ?? 0).rounded())
            let language = audioLanguageLabel(f)
            let isDefault = isDefaultAudioTrack(f)
            // Original/default tracks keep both quality tiers. Every other
            // language contributes its best tier, so multi-dub videos do not
            // fill the list with identical-looking variants.
            let key: String
            if isDefault || !hasDefault {
                key = "preferred-\(bitrateInt)"
            } else {
                key = "language-\(language.lowercased())"
            }
            if seenKeys.contains(key) { continue }
            seenKeys.insert(key)

            let ratePart = bitrate.map { " · \(Int($0.rounded())) kbps" } ?? ""
            var title = "\(label)\(ratePart)"
            if !language.isEmpty { title += " · \(language)" }
            if isDefault && hasDefault && !language.isEmpty { title += " (default)" }
            var detail = "M4A · audio only · single file"
            if isDefault && hasDefault { detail += " · original/default audio track" }
            result.append(DownloadPlan(
                selector: f.formatId,
                title: title,
                detail: detail,
                mediaType: .audio,
                ext: "m4a",
                height: nil,
                audioFormatId: f.formatId,
                isAdaptive: false,
                sizeBytes: f.byteSize,
                isEstimatedSize: f.isEstimatedSize,
                codecLabel: label,
                badge: "Audio · M4A",
                isProgressive: true
            ))
            if result.count >= 10 { break }
        }
        if !result.isEmpty {
            result += nonM4AAudioPlans(for: info, excluding: Set(result.compactMap(\.audioFormatId)))
            return result
        }

        // No AAC/M4A stream: offer the best remaining audio-only streams.
        result = nonM4AAudioPlans(for: info, excluding: [], limit: 8)
        return result
    }

    /// Best non-M4A audio streams (typically WebM/Opus). With the bundled FFmpeg
    /// these can be converted to the user's chosen audio output format.
    private static func nonM4AAudioPlans(for info: VideoInfo, excluding: Set<String>, limit: Int = 4) -> [DownloadPlan] {
        let candidates = preferNonDRC(audioCandidates(for: info).filter { !isM4A($0) && !excluding.contains($0.formatId) })
            .sorted(by: audioBetter)
        var result: [DownloadPlan] = []
        var perCodec: [String: Int] = [:]
        var seen = Set<String>()
        for f in candidates {
            let ext = (f.ext.isEmpty ? f.audioExt : f.ext).lowercased()
            let label = audioCodecLabel(f)
            if seen.contains(f.formatId) { continue }
            // Keep at most two quality tiers per codec/container.
            let codecKey = "\(label)-\(ext)"
            if perCodec[codecKey, default: 0] >= 2 { continue }
            let bitrate = f.abr ?? f.tbr
            let ratePart = bitrate.map { " · \(Int($0.rounded())) kbps" } ?? ""
            seen.insert(f.formatId)
            perCodec[codecKey, default: 0] += 1
            result.append(DownloadPlan(
                selector: f.formatId,
                title: "\(label)\(ratePart) · \(ext.isEmpty ? "Audio" : ext.uppercased())",
                detail: "\(ext.isEmpty ? "Audio" : ext.uppercased()) · audio only · convert with FFmpeg or keep original",
                mediaType: .audio,
                ext: ext.isEmpty ? "audio" : ext,
                height: nil,
                audioFormatId: f.formatId,
                isAdaptive: false,
                sizeBytes: f.byteSize,
                isEstimatedSize: f.isEstimatedSize,
                codecLabel: label,
                badge: "Audio · \(ext.isEmpty ? "Original" : ext.uppercased())",
                isProgressive: true
            ))
            if result.count >= limit { break }
        }
        return result
    }

    // MARK: Video formats

    public static func videoPlans(for info: VideoInfo, preference: VideoPreference) -> [DownloadPlan] {
        let usable = info.formats.filter { $0.hasVideo && isHTTP($0) && ($0.height ?? 0) > 0 }
        let audioForMP4 = bestAudioFormat(for: info, preferringVideoExt: "mp4")
        let audioForWebM = bestAudioFormat(for: info, preferringVideoExt: "webm")
        var plans: [DownloadPlan] = []

        // Adaptive plans: best video-only stream per (height, codec, container),
        // paired with the best audio stream for that container. FFmpeg merges
        // MP4 + M4A, WebM + Opus, and cross-container pairs (into MKV).
        var bestBySlot: [String: FormatInfo] = [:]
        for f in usable where f.isVideoOnly {
            let ext = f.ext.lowercased()
            let codec = videoCodecLabel(f.vcodec)
            let unknownCodec = f.vcodec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let include: Bool
            if ext == "mp4" {
                include = codecFamily(f.vcodec) != nil || unknownCodec
            } else if ext == "webm" {
                include = unknownCodec || ["VP9", "VP8", "AV1"].contains(codec)
            } else {
                include = false
            }
            guard include, let height = f.height else { continue }
            let key = "\(Int(height.rounded()))|\(codec)|\(ext)"
            if let current = bestBySlot[key] {
                if videoOnlyBetter(f, than: current) { bestBySlot[key] = f }
            } else {
                bestBySlot[key] = f
            }
        }

        for (_, video) in bestBySlot {
            guard let height = video.height else { continue }
            let h = Int(height.rounded())
            let videoExt = video.ext.lowercased()
            let codec = videoCodecLabel(video.vcodec)
            guard let audio = (videoExt == "webm" ? audioForWebM : audioForMP4) ?? bestAudioFormat(for: info, allowingNonM4A: true) else { continue }
            let audioExt = (audio.ext.isEmpty ? audio.audioExt : audio.ext).lowercased()
            let outputExt: String
            if videoExt == "mp4" && (audioExt == "m4a" || audioExt == "mp4") {
                outputExt = "mp4"
            } else if videoExt == "webm" && audioExt == "webm" {
                outputExt = "webm"
            } else {
                outputExt = "mkv"
            }
            let audioLabel = audioCodecLabel(audio)
            let audioRate = Int((audio.abr ?? audio.tbr ?? 0).rounded())
            let ratePart = audioRate > 0 ? " · \(audioLabel) \(audioRate) kbps" : ""
            let size = combinedSize(video.byteSize, video.isEstimatedSize, audio.byteSize, audio.isEstimatedSize)
            var detail: String
            var badge: String
            if outputExt == "mp4" {
                detail = "MP4 + M4A\(ratePart) · merged with FFmpeg"
                badge = "Merge · MP4"
                if codec == "AV1" { detail += " · AV1 needs a recent iPhone" }
            } else if outputExt == "webm" {
                detail = "WebM · \(codec) + \(audioLabel) · merged with FFmpeg · use an external player"
                badge = "Merge · WebM"
            } else {
                detail = "MKV · \(videoExt.uppercased()) + \(audioExt.uppercased())\(ratePart) · merged with FFmpeg · use an external player"
                badge = "Merge · MKV"
            }
            let suffix = outputExt == "mp4" ? "" : " (\(outputExt.uppercased()))"
            let displayCodec = codec == "Video" ? videoExt.uppercased() : codec
            plans.append(DownloadPlan(
                selector: "\(video.formatId)+\(audio.formatId)",
                title: "\(heightLabel(h, fps: video.fps)) · \(displayCodec)\(suffix)",
                detail: detail,
                mediaType: .video,
                ext: outputExt,
                height: h,
                fps: video.fps,
                videoFormatId: video.formatId,
                audioFormatId: audio.formatId,
                isAdaptive: true,
                sizeBytes: size.bytes,
                isEstimatedSize: size.estimated,
                codecLabel: codec,
                badge: badge,
                isProgressive: false
            ))
        }

        // Single-file progressive streams. MP4 and WebM are both usable now;
        // WebM plays in external players (Quick Look cannot preview it).
        var seenProgressive = Set<String>()
        for f in usable where f.isProgressive && !seenProgressive.contains(f.formatId) {
            let ext = f.ext.lowercased()
            guard ext == "mp4" || ext == "webm" else { continue }
            guard let height = f.height else { continue }
            let codec = videoCodecLabel(f.vcodec)
            let unknownCodec = f.vcodec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if ext == "mp4" && codecFamily(f.vcodec) == nil && !unknownCodec { continue }
            if ext == "webm" && !["VP9", "VP8", "AV1"].contains(codec) && !unknownCodec { continue }
            seenProgressive.insert(f.formatId)
            let h = Int(height.rounded())
            let suffix = ext == "mp4" ? "" : " (\(ext.uppercased()))"
            let displayCodec = codec == "Video" ? ext.uppercased() : codec
            var detail = "\(ext.uppercased()) · single file · no merging"
            if ext == "webm" { detail += " · use an external player" }
            plans.append(DownloadPlan(
                selector: f.formatId,
                title: "\(heightLabel(h, fps: f.fps)) · \(displayCodec)\(suffix)",
                detail: detail,
                mediaType: .video,
                ext: ext,
                height: h,
                fps: f.fps,
                videoFormatId: f.formatId,
                audioFormatId: nil,
                isAdaptive: false,
                sizeBytes: f.byteSize,
                isEstimatedSize: f.isEstimatedSize,
                codecLabel: codec,
                badge: ext == "mp4" ? "Single file" : "Single · WebM",
                isProgressive: true
            ))
        }

        return plans.sorted { a, b in
            if a.sortHeight != b.sortHeight { return a.sortHeight > b.sortHeight }
            if a.isAdaptive != b.isAdaptive { return a.isAdaptive }
            let rankA = codecRank(a, preference)
            let rankB = codecRank(b, preference)
            if rankA != rankB { return rankA < rankB }
            let playableA = a.isPlayableInQuickLook ? 0 : 1
            let playableB = b.isPlayableInQuickLook ? 0 : 1
            if playableA != playableB { return playableA < playableB }
            if (a.fps ?? 0) != (b.fps ?? 0) { return (a.fps ?? 0) > (b.fps ?? 0) }
            return (a.sizeBytes ?? 0) > (b.sizeBytes ?? 0)
        }
    }

    private static func codecRank(_ plan: DownloadPlan, _ preference: VideoPreference) -> Int {
        switch preference {
        case .compatibility:
            switch plan.codecLabel {
            case "H.264": return 0
            case "HEVC": return 1
            case "AV1": return 2
            case "VP9": return 3
            case "VP8": return 4
            default: return 5
            }
        case .quality:
            switch plan.codecLabel {
            case "AV1": return 0
            case "HEVC": return 1
            case "VP9": return 2
            case "H.264": return 3
            case "VP8": return 4
            default: return 5
            }
        }
    }

    private static func videoOnlyBetter(_ a: FormatInfo, than b: FormatInfo) -> Bool {
        let fpsA = a.fps ?? 0
        let fpsB = b.fps ?? 0
        if fpsA != fpsB { return fpsA > fpsB }
        let rateA = a.tbr ?? a.vbr ?? 0
        let rateB = b.tbr ?? b.vbr ?? 0
        if rateA != rateB { return rateA > rateB }
        return (a.byteSize ?? 0) > (b.byteSize ?? 0)
    }

    private static func combinedSize(
        _ a: Int64?, _ aEstimated: Bool, _ b: Int64?, _ bEstimated: Bool
    ) -> (bytes: Int64?, estimated: Bool) {
        switch (a, b) {
        case (nil, nil): return (nil, false)
        case let (x?, nil): return (x, aEstimated)
        case let (nil, y?): return (y, bEstimated)
        case let (x?, y?): return (x + y, aEstimated || bEstimated)
        }
    }

    // MARK: Selection

    public static func plans(for info: VideoInfo, mediaType: MediaType, preference: VideoPreference) -> [DownloadPlan] {
        switch mediaType {
        case .video: return videoPlans(for: info, preference: preference)
        case .audio: return audioPlans(for: info)
        }
    }

    /// Best plan subject to the user's resolution cap. If nothing fits under the
    /// cap, the smallest available resolution is chosen instead of the largest.
    public static func suggestedPlan(
        for info: VideoInfo, mediaType: MediaType, preference: VideoPreference, maxResolution: Int
    ) -> DownloadPlan? {
        switch mediaType {
        case .audio:
            return audioPlans(for: info).first
        case .video:
            let all = videoPlans(for: info, preference: preference)
            guard !all.isEmpty else { return nil }
            let pool: [DownloadPlan]
            if maxResolution > 0 {
                let under = all.filter { $0.sortHeight > 0 && $0.sortHeight <= maxResolution }
                if !under.isEmpty {
                    pool = under
                } else {
                    let smallest = all.map(\.sortHeight).filter { $0 > 0 }.min() ?? 0
                    pool = all.filter { $0.sortHeight == smallest }
                }
            } else {
                pool = all
            }

            // Compatibility means "plays in Quick Look on every iOS 17 iPhone":
            // prefer the best H.264 plan even when AV1/VP9 offers more pixels.
            // If no H.264 exists, prefer MP4 plans over WebM/MKV.
            let chosenPool: [DownloadPlan]
            if preference == .compatibility {
                let h264 = pool.filter { $0.codecLabel == "H.264" }
                if !h264.isEmpty {
                    chosenPool = h264
                } else {
                    let mp4 = pool.filter { $0.ext == "mp4" }
                    chosenPool = mp4.isEmpty ? pool : mp4
                }
            } else {
                chosenPool = pool
            }

            let sorted = chosenPool.sorted { a, b in
                if a.sortHeight != b.sortHeight { return a.sortHeight > b.sortHeight }
                let rankA = codecRank(a, preference)
                let rankB = codecRank(b, preference)
                if rankA != rankB { return rankA < rankB }
                let playableA = a.isPlayableInQuickLook ? 0 : 1
                let playableB = b.isPlayableInQuickLook ? 0 : 1
                if playableA != playableB { return playableA < playableB }
                if (a.fps ?? 0) != (b.fps ?? 0) { return (a.fps ?? 0) > (b.fps ?? 0) }
                if a.isAdaptive != b.isAdaptive { return a.isAdaptive }
                return (a.sizeBytes ?? 0) > (b.sizeBytes ?? 0)
            }
            var best = sorted[0]
            best.isSuggested = true
            return best
        }
    }

    public static func suggestedPlan(
        for info: VideoInfo, mediaType: MediaType, settings: ImbellisSettings
    ) -> DownloadPlan? {
        suggestedPlan(
            for: info, mediaType: mediaType,
            preference: settings.videoPreference, maxResolution: settings.maxResolution
        )
    }

    /// Selector used when a playlist is downloaded without fetching formats for
    /// every item. Video: H.264/AV1 MP4 + M4A, then WebM VP9 + Opus, then best.
    public static func autoPlan(
        mediaType: MediaType, preference: VideoPreference, maxResolution: Int
    ) -> DownloadPlan {
        if mediaType == .audio {
            return DownloadPlan(
                selector: "bestaudio[ext=m4a]/bestaudio",
                title: "Auto · M4A (AAC)",
                detail: "Best audio stream chosen per item · converted to your audio output format",
                mediaType: .audio,
                ext: "m4a",
                isAdaptive: false,
                codecLabel: "AAC",
                badge: "Auto",
                isProgressive: true,
                isAuto: true
            )
        }
        let cap = maxResolution > 0 ? "[height<=?\(maxResolution)]" : ""
        let preferred: String
        let fallback: String
        let preferenceLabel: String
        switch preference {
        case .compatibility:
            preferred = "avc1"
            fallback = "av01"
            preferenceLabel = "H.264 + AAC"
        case .quality:
            preferred = "av01"
            fallback = "avc1"
            preferenceLabel = "AV1 preferred"
        }
        let selector = [
            "bestvideo\(cap)[ext=mp4][vcodec^=\(preferred)]+bestaudio[ext=m4a]",
            "bestvideo\(cap)[ext=mp4][vcodec^=\(preferred)]+bestaudio",
            "bestvideo\(cap)[ext=mp4][vcodec^=\(fallback)]+bestaudio[ext=m4a]",
            "bestvideo\(cap)[ext=webm][vcodec^=vp9]+bestaudio[ext=webm]",
            "best[ext=mp4]\(cap)",
            "best\(cap)",
        ].joined(separator: "/")
        let capLabel = maxResolution > 0 ? "up to \(maxResolution)p" : "highest quality"
        return DownloadPlan(
            selector: selector,
            title: "Auto · \(capLabel) · \(preferenceLabel)",
            detail: "Formats chosen per playlist item · merged with FFmpeg when needed",
            mediaType: .video,
            ext: "mp4",
            height: maxResolution > 0 ? maxResolution : nil,
            isAdaptive: true,
            codecLabel: preference == .compatibility ? "H.264" : "AV1",
            badge: "Auto",
            isProgressive: false,
            isAuto: true
        )
    }
}
