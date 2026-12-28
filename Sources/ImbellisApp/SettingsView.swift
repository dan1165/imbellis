import SwiftUI
import ImbellisCore

struct SettingsSectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.appSectionHeader)
            .foregroundStyle(Theme.textSecondary)
            .textCase(nil)
    }
}

struct SettingsRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var value: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 30, height: 30)
                .background(Theme.chipSelected, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                downloadSection
                ytdlpSection
                appSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(ImbellisBackground())
            .navigationTitle("Settings")
            .tint(Theme.accent)
        }
    }

    // MARK: Download

    @ViewBuilder
    private var downloadSection: some View {
        let s = store.settings
        Section {
            NavigationLink {
                FormatSettingsView()
            } label: {
                SettingsRow(
                    icon: "slider.horizontal.3",
                    title: "Format & quality",
                    subtitle: formatSummary(s)
                )
            }
            NavigationLink {
                ExtrasSettingsView()
            } label: {
                SettingsRow(
                    icon: "captions.bubble",
                    title: "Subtitles, artwork & playlists",
                    subtitle: extrasSummary(s)
                )
            }
            NavigationLink {
                NetworkSettingsView()
            } label: {
                SettingsRow(
                    icon: "network",
                    title: "Network & advanced",
                    subtitle: networkSummary(s)
                )
            }
            NavigationLink {
                CookieProfilesView()
            } label: {
                SettingsRow(
                    icon: "key.fill",
                    title: "Cookies",
                    subtitle: cookieSummary(s)
                )
            }
            NavigationLink {
                TemplateListView()
            } label: {
                SettingsRow(
                    icon: "terminal",
                    title: "Command templates",
                    subtitle: app.templates.count == 1 ? "1 template" : "\(app.templates.count) templates"
                )
            }
        } header: {
            SettingsSectionHeader("Download")
        }
        .listRowBackground(Theme.surface)
    }

    private func formatSummary(_ s: ImbellisSettings) -> String {
        let pref = s.videoPreference == .compatibility ? "H.264" : "Best quality"
        let container: String
        switch s.videoContainer {
        case .auto: container = "Auto"
        case .mp4: container = "MP4"
        case .mkv: container = "MKV"
        }
        return "\(pref) · ≤\(s.resolution.shortLabel) · \(container) · \(s.audioFormat.displayName.components(separatedBy: " —").first ?? "")"
    }

    private func extrasSummary(_ s: ImbellisSettings) -> String {
        var parts: [String] = []
        if s.embedSubtitles { parts.append("embedded subs") } else if s.writeSubtitles { parts.append("subtitle files") } else { parts.append("no subtitles") }
        if s.embedMetadata { parts.append("metadata") }
        if s.embedThumbnail { parts.append("cover art") } else if s.writeThumbnail { parts.append("thumbnail file") }
        if s.sponsorBlockEnabled { parts.append("SponsorBlock") }
        return parts.joined(separator: " · ")
    }

    private func networkSummary(_ s: ImbellisSettings) -> String {
        var parts: [String] = ["\(s.concurrentFragments) fragments"]
        if s.proxyEnabled { parts.append("proxy") }
        if s.rateLimitEnabled { parts.append("rate limit") }
        if s.forceIPv4 { parts.append("IPv4") }
        if s.useDownloadArchive { parts.append("archive") }
        return parts.joined(separator: " · ")
    }

    private func cookieSummary(_ s: ImbellisSettings) -> String {
        if s.cookiesEnabled, let id = s.cookieProfileID, let profile = app.cookieProfiles.first(where: { $0.id == id }) {
            return "\(profile.name) · on"
        }
        return app.cookieProfiles.isEmpty ? "No profiles" : "Not sending"
    }

    // MARK: Updates

    @ViewBuilder
    private var ytdlpSection: some View {
        @Bindable var store = store
        let ytdlp = app.ytdlp
        let appUpdate = app.appUpdate
        Section {
            SettingsRow(
                icon: "arrow.down.app.fill",
                title: "yt-dlp",
                subtitle: ytdlp.hasUserArchive ? "\(ytdlp.updateChannelLabel) update" : "Bundled",
                value: ytdlp.displayVersion
            )

            if ytdlp.phase != .idle {
                statusRow(
                    icon: statusIcon(ytdlp.phase),
                    color: statusColor(ytdlp.phase),
                    text: ytdlp.phase.statusText,
                    working: ytdlp.isWorking
                )
            }

            Button {
                Task {
                    await app.ytdlp.update(force: false, channel: store.settings.ytdlpChannel)
                }
            } label: {
                updateButtonLabel(updateButtonTitle(ytdlp, settings: store.settings), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(ytdlp.isWorking || app.hasActiveDownload)
            .foregroundStyle((ytdlp.isWorking || app.hasActiveDownload) ? Theme.textSecondary : Theme.accent)

            Button {
                Task { await appUpdate.check() }
            } label: {
                updateButtonLabel("Check app update", systemImage: "arrow.down.circle")
            }
            .disabled(appUpdate.isWorking)
            .foregroundStyle(appUpdate.isWorking ? Theme.textSecondary : Theme.accent)

            if appUpdate.phase != .idle {
                statusRow(
                    icon: appStatusIcon(appUpdate.phase),
                    color: appStatusColor(appUpdate.phase),
                    text: appUpdate.phase.statusText,
                    working: appUpdate.isWorking
                )
            }

            if case .updateAvailable = appUpdate.phase {
                Link(destination: appUpdate.releasePageURL ?? AppUpdateManager.releasesPageURL) {
                    Label("Open app release", systemImage: "arrow.up.right.square")
                        .foregroundStyle(Theme.accent)
                }
            }

            if app.hasActiveDownload {
                Text("Updates pause while downloading.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Toggle(isOn: $store.settings.ytdlpAutoUpdate) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic updates")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Check yt-dlp at launch when due.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .tint(Theme.accent)

            Picker("Channel", selection: $store.settings.ytdlpChannel) {
                ForEach(YtdlpChannel.allCases, id: \.self) { channel in
                    Text(channel == .nightly ? "Nightly" : channel.displayName).tag(channel)
                }
            }
            .font(.subheadline)

            Picker("Check interval", selection: $store.settings.ytdlpUpdateInterval) {
                ForEach(YtdlpUpdateInterval.allCases, id: \.self) { interval in
                    Text(interval.displayName).tag(interval)
                }
            }
            .font(.subheadline)

            if !appUpdate.releaseNotes.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(appUpdate.releaseNotes.prefix(1800))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .textSelection(.enabled)
                        if let url = appUpdate.releasePageURL {
                            Link(destination: url) {
                                Label("Open release on GitHub", systemImage: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(appUpdate.latestVersion.isEmpty ? "Release notes" : "App release notes \(appUpdate.latestVersion)")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                .tint(Theme.textSecondary)
            }
        } header: {
            SettingsSectionHeader("Updates")
        }
        .listRowBackground(Theme.surface)
    }

    private func updateButtonLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
        }
    }

    private func statusRow(icon: String, color: Color, text: String, working: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            if working {
                ProgressView().controlSize(.small).tint(Theme.accent).padding(.top, 2)
            } else {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .font(.footnote.weight(.semibold))
                    .padding(.top, 2)
            }
            Text(text)
                .font(.footnote)
                .foregroundStyle(color == Theme.textSecondary ? Theme.textSecondary : Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func updateButtonTitle(_ manager: YtdlpManager, settings: ImbellisSettings) -> String {
        if manager.isWorking { return manager.phase.statusText }
        let remote = YtdlpVersion(manager.remoteVersion)
        let current = YtdlpVersion(manager.activeVersion)
        if !manager.remoteVersion.isEmpty, remote.isValid, current.isValid, current < remote {
            return "Install yt-dlp \(manager.remoteVersion)"
        }
        if manager.hasUserArchive, manager.installedChannel != settings.ytdlpChannel.rawValue {
            return "Switch to latest \(settings.ytdlpChannel.displayName) yt-dlp"
        }
        if manager.activeVersion.isEmpty { return "Download yt-dlp" }
        return "Check yt-dlp update"
    }

    private func statusIcon(_ phase: UpdatePhase) -> String {
        switch phase {
        case .upToDate: return "checkmark.circle.fill"
        case .updated: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private func statusColor(_ phase: UpdatePhase) -> Color {
        switch phase {
        case .upToDate: return Theme.textSecondary
        case .updated: return Theme.success
        case .failed: return Theme.error
        case .checking, .downloading, .verifying, .installing: return Theme.accent
        case .idle: return Theme.textSecondary
        }
    }

    private func appStatusIcon(_ phase: AppUpdatePhase) -> String {
        switch phase {
        case .upToDate: return "checkmark.circle.fill"
        case .updateAvailable: return "arrow.down.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.down.circle"
        }
    }

    private func appStatusColor(_ phase: AppUpdatePhase) -> Color {
        switch phase {
        case .updateAvailable: return Theme.accent
        case .failed: return Theme.error
        case .checking: return Theme.accent
        case .idle, .upToDate: return Theme.textSecondary
        }
    }

    // MARK: App

    @ViewBuilder
    private var appSection: some View {
        Section {
            Button(role: .destructive) {
                store.reset()
                app.showBanner("Settings restored to defaults", style: .info)
            } label: {
                Label("Reset all settings", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.error)
            }
        } header: {
            SettingsSectionHeader("App")
        } footer: {
            Text("Resetting settings does not delete downloads, templates, cookie profiles or an installed yt-dlp update.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder
    private var aboutSection: some View {
        Section {
            NavigationLink {
                AboutView()
            } label: {
                SettingsRow(
                    icon: "info.circle.fill",
                    title: "About Imbellis",
                    subtitle: "Version \(appVersion) · GPLv3 · Credits & engine info"
                )
            }
        } header: {
            SettingsSectionHeader("About")
        }
        .listRowBackground(Theme.surface)
    }

    private var appVersion: String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        return "\(short) (\(build))"
    }
}

// MARK: - Format settings

struct FormatSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(AppModel.self) private var app

    private let subtitleFormats = ["none", "srt", "vtt", "ass", "lrc"]

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Preference", selection: $store.settings.videoPreference) {
                    Text("Compatibility (H.264 + AAC)").tag(VideoPreference.compatibility)
                    Text("Best quality (AV1/VP9 when available)").tag(VideoPreference.quality)
                }
                .font(.subheadline)
                Picker("Resolution cap", selection: $store.settings.resolution) {
                    ForEach(ResolutionCap.allCases) { cap in
                        Text(cap.displayName).tag(cap)
                    }
                }
                .font(.subheadline)
                Picker("Video container", selection: $store.settings.videoContainer) {
                    ForEach(VideoContainer.allCases) { container in
                        Text(container.displayName).tag(container)
                    }
                }
                .font(.subheadline)
                Text(store.settings.videoContainer.detail)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } header: {
                SettingsSectionHeader("Video")
            } footer: {
                Text("Compatibility picks the best H.264 + AAC MP4 (fast stream-copy merge, plays in Quick Look on every iOS 17 iPhone). Best quality prefers AV1, then HEVC, VP9 and H.264 at the highest resolution under the cap. MP4 + M4A and WebM + Opus pairs are merged on-device by the bundled FFmpeg library; cross-container pairs become MKV. Format selection lists WebM/VP9 + Opus plans too; choose MP4 as the container to transcode them into a Quick Look-compatible file.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Picker("Audio output format", selection: $store.settings.audioFormat) {
                    ForEach(AudioOutputFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .font(.subheadline)
                if store.settings.audioFormat != .original {
                    Picker("Audio quality", selection: $store.settings.audioQuality) {
                        Text("Best (0)").tag("0")
                        Text("High (2)").tag("2")
                        Text("Medium (5)").tag("5")
                        Text("Low (8)").tag("8")
                    }
                    .font(.subheadline)
                }
            } header: {
                SettingsSectionHeader("Audio")
            } footer: {
                Text("Audio-only downloads use yt-dlp's extract-audio step through the bundled FFmpeg library. M4A (AAC) is the default and plays everywhere; MP3, FLAC and Opus are also available. Choose Original to keep the source container (for example WebM/Opus) without conversion. Track number, album, date, title and cover art can be embedded from the Subtitles, artwork & playlists screen.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                LabeledContent("FFmpeg", value: app.ytdlp.ffmpegVersion.isEmpty ? "In-process library" : "In-process \(app.ytdlp.ffmpegVersion)")
                LabeledContent("JavaScript runtime", value: app.ytdlp.jsRuntime.isEmpty ? "JavaScriptCore (in-process)" : app.ytdlp.jsRuntime)
                LabeledContent("Merging", value: "FFmpeg (in-process, no subprocess)")
            } header: {
                SettingsSectionHeader("Engine")
            } footer: {
                Text("Imbellis links an FFmpeg CLI library into the app so yt-dlp's own post-processors (merger, extract-audio, recoder, remuxer, metadata, subtitles, thumbnails, SponsorBlock cut) run in-process. No helper executable is launched. AVFoundation remains as a fallback merger only if the FFmpeg bridge is unavailable.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Text("Format selection now includes single-file MP4/WebM streams and FFmpeg merge pairs for MP4, WebM and MKV. WebM and MKV files are valid downloads but Quick Look cannot preview them; set Video container to MP4 to transcode them to H.264/AAC automatically. HLS-only formats that yt-dlp cannot download as a plain file remain excluded.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ImbellisBackground())
        .navigationTitle("Format & quality")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.accent)
    }
}

// MARK: - Extras settings

struct ExtrasSettingsView: View {
    @Environment(SettingsStore.self) private var store

    private let subtitleFormats = ["none", "srt", "vtt", "ass", "lrc"]

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Write subtitles / captions", isOn: $store.settings.writeSubtitles)
                    .font(.subheadline)
                Toggle("Embed subtitles in the media file", isOn: $store.settings.embedSubtitles)
                    .font(.subheadline)
                if store.settings.embedSubtitles {
                    Toggle("Keep subtitle files after embedding", isOn: $store.settings.keepSubtitleFiles)
                        .font(.subheadline)
                }
                if store.settings.writeSubtitles || store.settings.embedSubtitles {
                    Toggle("Include auto-generated captions", isOn: $store.settings.autoSubtitles)
                        .font(.subheadline)
                    if store.settings.autoSubtitles {
                        Toggle("Include auto-translated captions", isOn: $store.settings.autoTranslatedSubtitles)
                            .font(.subheadline)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Subtitle languages")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.textSecondary)
                        TextField("en.*,.*-orig", text: $store.settings.subtitleLanguages)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.subheadline)
                    }
                    Picker("Convert subtitles to", selection: $store.settings.convertSubtitleFormat) {
                        ForEach(subtitleFormats, id: \.self) { format in
                            Text(format == "none" ? "Keep source format" : format.uppercased()).tag(format)
                        }
                    }
                    .font(.subheadline)
                }
            } header: {
                SettingsSectionHeader("Subtitles")
            } footer: {
                Text("Imbellis passes subtitle choices to yt-dlp. Embedding uses FFmpeg (mov_text in MP4, WebVTT in WebM, SRT/ASS in MKV) and needs a supported container. Convert subtitles to SRT/VTT/ASS/LRC with FFmpeg. Language codes follow yt-dlp syntax, for example en.*,.*-orig or en.*,id.*.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle("Embed metadata and chapters", isOn: $store.settings.embedMetadata)
                    .font(.subheadline)
                Toggle("Embed thumbnail artwork", isOn: $store.settings.embedThumbnail)
                    .font(.subheadline)
                Toggle("Write thumbnail image file", isOn: $store.settings.writeThumbnail)
                    .font(.subheadline)
            } header: {
                SettingsSectionHeader("Metadata and artwork")
            } footer: {
                Text("Metadata embedding adds title, artist, date, description, chapters (video) and audio album/track fields through FFmpeg. Cover art is embedded into MP4/M4A/MP3/FLAC files; yt-dlp warns if a container does not support it. Write thumbnail keeps the cover image next to the media as a sidecar file.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle("Remove SponsorBlock segments", isOn: $store.settings.sponsorBlockEnabled)
                    .font(.subheadline)
                if store.settings.sponsorBlockEnabled {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Categories")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.textSecondary)
                        TextField("default", text: $store.settings.sponsorBlockCategories)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.subheadline)
                    }
                }
            } header: {
                SettingsSectionHeader("SponsorBlock")
            } footer: {
                Text("Uses SponsorBlock categories such as default, sponsor, selfpromo, intro, outro, preview, music_offtopic or all. yt-dlp queries the SponsorBlock API and removes marked ranges with FFmpeg. Removal re-encodes those sections and requires a brief network request at download time.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Stepper(value: $store.settings.playlistEnd, in: 10...500, step: 10) {
                    Text("Playlist scan limit: \(store.settings.playlistEnd) items")
                        .font(.subheadline)
                }
                Toggle("Save playlists in a title subfolder", isOn: $store.settings.subdirectoryPlaylistTitle)
                    .font(.subheadline)
                Toggle("Subfolder per extractor", isOn: $store.settings.subdirectoryExtractor)
                    .font(.subheadline)
                Toggle("Restrict filenames to ASCII", isOn: $store.settings.restrictFilenames)
                    .font(.subheadline)
            } header: {
                SettingsSectionHeader("Playlists and filenames")
            } footer: {
                Text("Imbellis reads up to the scan limit of playlist entries, which keeps very large playlists fast to open. You can still choose a subset on the playlist screen. Filenames use yt-dlp's %(title).200B [%(id)s].%(ext)s template.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle("Keep downloads private by default", isOn: $store.settings.privateMode)
                    .font(.subheadline)
            } header: {
                SettingsSectionHeader("Private downloads")
            } footer: {
                Text("Private downloads still save their files in the download folder; they are simply not listed in Downloads. You can override this for each download in the configure sheet.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ImbellisBackground())
        .navigationTitle("Subtitles & extras")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.accent)
    }
}

// MARK: - Network settings

struct NetworkSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Force IPv4", isOn: $store.settings.forceIPv4)
                    .font(.subheadline)
                Toggle("Use a proxy", isOn: $store.settings.proxyEnabled)
                    .font(.subheadline)
                if store.settings.proxyEnabled {
                    TextField("http://127.0.0.1:8080", text: $store.settings.proxyURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.subheadline)
                    Text("Format: http://host:port or socks5://host:port")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Toggle("Custom User-Agent", isOn: $store.settings.userAgentEnabled)
                    .font(.subheadline)
                if store.settings.userAgentEnabled {
                    TextField("Mozilla/5.0 …", text: $store.settings.userAgent)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline)
                }
            } header: {
                SettingsSectionHeader("Connection")
            } footer: {
                Text("These options are passed to yt-dlp for both analysis and downloads. A custom User-Agent is also sent when cookies are enabled, matching Imbellis's cookie handling.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Stepper(value: $store.settings.concurrentFragments, in: 1...32) {
                    Text("Concurrent fragments: \(store.settings.concurrentFragments)")
                        .font(.subheadline)
                }
                Toggle("Rate limit downloads", isOn: $store.settings.rateLimitEnabled)
                    .font(.subheadline)
                if store.settings.rateLimitEnabled {
                    HStack(spacing: 8) {
                        TextField("1000", text: $store.settings.maxRateKbps)
                            .keyboardType(.numberPad)
                            .font(.subheadline)
                        Text("KiB/s (1–1,000,000)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            } header: {
                SettingsSectionHeader("Speed")
            } footer: {
                Text("Concurrent fragments speed up segmented downloads. The rate limit is applied per download. Invalid rate values are ignored rather than stopping the download.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                NavigationLink {
                    CookieProfilesView()
                } label: {
                    SettingsRow(
                        icon: "key.fill",
                        title: "Cookie profiles",
                        subtitle: app.cookieProfiles.isEmpty
                            ? "Sign in or import cookies.txt"
                            : "\(app.cookieProfiles.count) saved",
                        value: nil
                    )
                }
                Toggle("Send cookies with requests", isOn: $store.settings.cookiesEnabled)
                    .font(.subheadline)
                    .disabled(app.cookieProfiles.isEmpty)
            } header: {
                SettingsSectionHeader("Cookies")
            } footer: {
                Text("Cookies are only sent when this is on and a profile with saved cookies is selected. If no cookies are available, Imbellis leaves the option off. Use cookies only for accounts and content you are allowed to access.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle("Use download archive", isOn: $store.settings.useDownloadArchive)
                    .font(.subheadline)
                Toggle("Debug logging", isOn: $store.settings.debugLogging)
                    .font(.subheadline)
            } header: {
                SettingsSectionHeader("Advanced")
            } footer: {
                Text("The download archive records finished items so later runs skip them. Debug logging adds verbose yt-dlp output to the task logs; it can be useful when reporting a problem.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ImbellisBackground())
        .navigationTitle("Network & advanced")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.accent)
    }
}
