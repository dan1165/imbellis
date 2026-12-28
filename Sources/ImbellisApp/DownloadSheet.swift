import SwiftUI
import UIKit
import ImbellisCore

struct DownloadSheet: View {
    let context: DownloadContext

    @Environment(AppModel.self) private var app
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var prepared = false
    @State private var effective = ImbellisSettings()
    @State private var mediaType: MediaType = .video
    @State private var selectedPlan: DownloadPlan?
    @State private var templateID: UUID?

    private var selectedTemplate: CommandTemplate? {
        guard let templateID else { return nil }
        return app.templates.first { $0.id == templateID }
    }

    private var suggestedPlan: DownloadPlan? {
        if let video = context.video {
            return FormatPlanner.suggestedPlan(for: video, mediaType: mediaType, settings: effective)
        }
        return nil
    }

    private var activePlan: DownloadPlan? {
        if let selectedPlan { return selectedPlan }
        return fallbackPlan(for: mediaType)
    }

    private var displayedPlan: DownloadPlan {
        activePlan ?? FormatPlanner.autoPlan(
            mediaType: mediaType,
            preference: effective.videoPreference,
            maxResolution: effective.maxResolution
        )
    }

    private var canSubmit: Bool {
        selectedTemplate != nil || activePlan != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    heading
                    mediaCard
                    if context.isPlaylist {
                        playlistSummary
                    }
                    generalSection
                    formatSection
                    templateSection
                    advancedSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .imbellisScreenBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .principal) {
                    Text("Configure")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionBar
            }
            .onAppear(perform: prepareIfNeeded)
            .onChange(of: mediaType) { _, newValue in
                guard templateID == nil else { return }
                selectedPlan = fallbackPlan(for: newValue)
                if newValue == .audio {
                    effective.embedSubtitles = false
                    effective.keepSubtitleFiles = false
                }
            }
            .onChange(of: templateID) { _, newValue in
                if newValue == nil, selectedPlan == nil || selectedPlan?.mediaType != mediaType {
                    selectedPlan = fallbackPlan(for: mediaType)
                }
            }
        }
    }

    // MARK: Heading and media card

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Configure before downloading")
                .font(.appCardTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(context.isPlaylist ? "Adjust this playlist download" : "Adjust this download")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.top, 4)
    }

    private var mediaCard: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteThumbnail(url: URL(string: context.thumbnail), width: 112, height: 72, cornerRadius: 14)
            VStack(alignment: .leading, spacing: 5) {
                Text(context.title)
                    .font(.appCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(3)
                Text(context.author)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let video = context.video {
                        TagBadge(text: video.extractorLabel.uppercased())
                        if let duration = DisplayFormat.duration(video.duration).nonEmpty {
                            TagBadge(text: duration, tint: Theme.textSecondary, background: Theme.surfaceHigh)
                        }
                    } else if let playlist = context.playlist {
                        TagBadge(text: "PLAYLIST")
                        TagBadge(text: "\(context.selectedPlaylistItems.count) selected", tint: Theme.textSecondary, background: Theme.surfaceHigh)
                        if playlist.isTruncated {
                            TagBadge(text: "partial", tint: Theme.warning, background: Theme.warningContainer)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .imbellisCard(padding: 12, radius: 20)
    }

    private var playlistSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "list.number")
                    .foregroundStyle(Theme.accent)
                Text("\(context.selectedPlaylistItems.count) playlist items selected")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            if selectedTemplate != nil {
                Text("The command template runs once against the playlist URL and decides which items to download. Its files are saved in Imbellis/Commands.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if effective.downloadPlaylist {
                Text("Each selected item gets its own queue entry and Downloads entry. "
                     + (effective.subdirectoryPlaylistTitle
                        ? "Files are saved in a folder named after the playlist."
                        : "Files are saved directly in the download folder."))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("“Download every selected item” is off. Only the first selected item will be downloaded.")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.infoContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: General

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("General")
            VStack(alignment: .leading, spacing: 14) {
                if selectedTemplate == nil {
                    Picker("Download", selection: $mediaType) {
                        Text("Video").tag(MediaType.video)
                        Text("Audio only").tag(MediaType.audio)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mediaType) { _, _ in
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }

                if context.isPlaylist && selectedTemplate == nil {
                    Toggle(isOn: $effective.downloadPlaylist) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Download every selected item")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text(context.selectedPlaylistItems.count == 1
                                 ? "1 item is selected in the playlist."
                                 : "When off, only the first selected item is downloaded.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .tint(Theme.accent)
                }

                if selectedTemplate == nil {
                    Toggle(isOn: $effective.writeSubtitles) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Write subtitles / captions")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Save VTT/SRT files next to the media.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .tint(Theme.accent)

                    if mediaType == .video {
                        Toggle(isOn: $effective.embedSubtitles) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Embed subtitles into the video")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text("FFmpeg adds a subtitle track to MP4, WebM or MKV.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .tint(Theme.accent)
                        if effective.embedSubtitles {
                            Toggle("Keep subtitle files after embedding", isOn: $effective.keepSubtitleFiles)
                                .font(.footnote)
                                .tint(Theme.accent)
                        }
                    }

                    if effective.writeSubtitles || effective.embedSubtitles {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Subtitle languages")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.textSecondary)
                            TextField("en.*,.*-orig", text: $effective.subtitleLanguages)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 12)
                                .frame(height: 40)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.outline, lineWidth: 1))
                            Toggle("Include auto-generated captions", isOn: $effective.autoSubtitles)
                                .font(.footnote)
                                .tint(Theme.accent)
                            Picker("Convert subtitles", selection: $effective.convertSubtitleFormat) {
                                Text("Keep format").tag("none")
                                Text("SRT").tag("srt")
                                Text("VTT").tag("vtt")
                                Text("ASS").tag("ass")
                                Text("LRC").tag("lrc")
                            }
                            .font(.footnote)
                        }
                        .padding(.leading, 2)
                    }

                    Toggle(isOn: $effective.embedMetadata) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Embed metadata & chapters")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Title, artist, date, description and chapters via FFmpeg.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .tint(Theme.accent)

                    Toggle(isOn: $effective.embedThumbnail) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Embed thumbnail artwork")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Adds cover art to MP4/M4A/MP3/FLAC when the container supports it.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .tint(Theme.accent)

                    Toggle(isOn: $effective.writeThumbnail) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Write thumbnail image file")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Saves the cover image beside the download.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .tint(Theme.accent)

                    if mediaType == .video {
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Video container", selection: $effective.videoContainer) {
                                ForEach(VideoContainer.allCases) { container in
                                    Text(container.displayName).tag(container)
                                }
                            }
                            .font(.footnote)
                            Text(effective.videoContainer.detail)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Audio output format", selection: $effective.audioFormat) {
                                ForEach(AudioOutputFormat.allCases) { format in
                                    Text(format.displayName).tag(format)
                                }
                            }
                            .font(.footnote)
                            Text("M4A uses AAC; FLAC and Opus are converted with FFmpeg. Original keeps the source audio container.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Text("A command template is selected. Format, subtitles and thumbnail options are controlled by the template; cookies, archive and filename options below still apply.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .imbellisCard(padding: 14, radius: 20)
        }
    }

    // MARK: Format

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Format")
            if let template = selectedTemplate {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "terminal.fill")
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(template.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(template.template)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(3)
                        Text("Custom yt-dlp command · saved to Imbellis/Commands")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .imbellisCard(padding: 14, radius: 20)
            } else if let video = context.video {
                NavigationLink {
                    FormatPickerView(
                        info: video,
                        preference: effective.videoPreference,
                        maxResolution: effective.maxResolution,
                        mediaType: $mediaType,
                        selectedPlan: $selectedPlan
                    )
                } label: {
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 4) {
                            if let plan = activePlan {
                                Text(plan.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(plan.detail)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    TagBadge(text: plan.badge)
                                    Text(DisplayFormat.planSize(plan.sizeBytes, estimated: plan.isEstimatedSize))
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            } else {
                                Text("No compatible format in this category")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.error)
                                Text("Switch to Audio only or pick another link.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 4)
                        Text("Change")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 2)
                    }
                    .imbellisCard(padding: 14, radius: 20)
                }
                .buttonStyle(.plain)
            } else {
                // Playlist: formats are resolved per item by yt-dlp.
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "wand.and.stars")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayedPlan.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(displayedPlan.detail)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Playlist formats are selected automatically for each item. Change the codec preference or resolution cap in Settings › Format & quality.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .imbellisCard(padding: 14, radius: 20)
            }
        }
    }

    // MARK: Command template

    private var templateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Command template")
            VStack(alignment: .leading, spacing: 9) {
                Picker(selection: $templateID) {
                    Text("None — standard download").tag(UUID?.none)
                    ForEach(app.templates) { template in
                        Text(template.name).tag(Optional(template.id))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "terminal")
                            .foregroundStyle(Theme.accent)
                        Text("Run custom command")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
                .pickerStyle(.menu)
                .tint(Theme.accent)

                Text("Optional. A template replaces the format selection with custom yt-dlp arguments and saves its files in Imbellis/Commands. Edit templates in Settings.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .imbellisCard(padding: 14, radius: 20)
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Advanced")
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Keep private (hide from Downloads)", isOn: $effective.privateMode)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    Toggle("Subfolder for this extractor", isOn: $effective.subdirectoryExtractor)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    if context.isPlaylist && effective.downloadPlaylist {
                        Toggle("Playlist title subfolder", isOn: $effective.subdirectoryPlaylistTitle)
                            .font(.subheadline)
                            .tint(Theme.accent)
                    }
                    Toggle("Restrict filenames to ASCII", isOn: $effective.restrictFilenames)
                        .font(.subheadline)
                        .tint(Theme.accent)

                    Divider().overlay(Theme.outline.opacity(0.6))

                    Toggle("Send cookies", isOn: $effective.cookiesEnabled)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    Text(cookieFootnote)
                        .font(.caption)
                        .foregroundStyle(effective.cookiesEnabled && app.cookiesPath(for: effective) == nil ? Theme.warning : Theme.textSecondary)

                    Toggle("Force IPv4", isOn: $effective.forceIPv4)
                        .font(.subheadline)
                        .tint(Theme.accent)

                    Toggle("Use download archive", isOn: $effective.useDownloadArchive)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    if effective.useDownloadArchive {
                        Text("Items already recorded in the archive are skipped on later downloads.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Stepper(value: $effective.concurrentFragments, in: 1...32) {
                        Text("Concurrent fragments: \(effective.concurrentFragments)")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textPrimary)
                    }

                    Toggle("Rate limit", isOn: $effective.rateLimitEnabled)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    if effective.rateLimitEnabled {
                        HStack(spacing: 8) {
                            TextField("1000", text: $effective.maxRateKbps)
                                .keyboardType(.numberPad)
                                .padding(.horizontal, 12)
                                .frame(height: 40)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.outline, lineWidth: 1))
                                .frame(maxWidth: 130)
                            Text("KiB/s (1–1,000,000)")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }

                    Toggle("Proxy", isOn: $effective.proxyEnabled)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    if effective.proxyEnabled {
                        TextField("http://127.0.0.1:8080", text: $effective.proxyURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.outline, lineWidth: 1))
                    }

                    Toggle("Custom User-Agent", isOn: $effective.userAgentEnabled)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    if effective.userAgentEnabled {
                        TextField("Mozilla/5.0 …", text: $effective.userAgent)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.outline, lineWidth: 1))
                    }

                    Divider().overlay(Theme.outline.opacity(0.6))

                    Toggle("Remove SponsorBlock segments", isOn: $effective.sponsorBlockEnabled)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    if effective.sponsorBlockEnabled {
                        TextField("default", text: $effective.sponsorBlockCategories)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.outline, lineWidth: 1))
                        Text("SponsorBlock categories, e.g. default, sponsor, selfpromo, intro, outro, music_offtopic or all. FFmpeg cuts the marked ranges.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Toggle("Debug logging", isOn: $effective.debugLogging)
                        .font(.subheadline)
                        .tint(Theme.accent)
                }
                .padding(.top, 12)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape.2")
                        .foregroundStyle(Theme.accent)
                    Text("Network, output and logging options")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .tint(Theme.textSecondary)
            .imbellisCard(padding: 14, radius: 20)
        }
    }

    private var cookieFootnote: String {
        if let id = effective.cookieProfileID, let profile = app.cookieProfiles.first(where: { $0.id == id }) {
            if !app.cookieFileExists(for: profile) {
                return "“\(profile.name)” has no captured cookies yet. Sign in again from Settings › Cookies."
            }
            return "Uses the “\(profile.name)” profile saved in Settings › Cookies."
        }
        return "No cookie profile is selected. Create or import one in Settings › Cookies."
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Label("Cancel", systemImage: "xmark.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ImbellisSecondaryButtonStyle())

            Button {
                submit()
            } label: {
                Label("Download", systemImage: "arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ImbellisPrimaryButtonStyle())
            .disabled(!canSubmit)
            .opacity(canSubmit ? 1 : 0.45)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.background.opacity(0.96))
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.outline.opacity(0.45)).frame(height: 0.7)
        }
    }

    // MARK: Logic

    private func prepareIfNeeded() {
        guard !prepared else { return }
        prepared = true
        effective = settingsStore.settings
        if let video = context.video,
           FormatPlanner.suggestedPlan(for: video, mediaType: .video, settings: effective) == nil,
           FormatPlanner.suggestedPlan(for: video, mediaType: .audio, settings: effective) != nil {
            // No muxable video plan: start on Audio only instead of showing an
            // unusable format section.
            mediaType = .audio
        }
        selectedPlan = fallbackPlan(for: mediaType)
    }

    private func fallbackPlan(for type: MediaType) -> DownloadPlan? {
        if let video = context.video {
            return FormatPlanner.suggestedPlan(for: video, mediaType: type, settings: effective)
        }
        return FormatPlanner.autoPlan(
            mediaType: type,
            preference: effective.videoPreference,
            maxResolution: effective.maxResolution
        )
    }

    private func submit() {
        guard canSubmit else {
            app.showBanner("Choose a compatible format or a command template first.", style: .error)
            return
        }
        let plan = activePlan ?? FormatPlanner.autoPlan(
            mediaType: mediaType,
            preference: effective.videoPreference,
            maxResolution: effective.maxResolution
        )
        // Snapshot the per-download options so changing Settings later does not
        // alter a queued item.
        let snapshot = effective
        app.enqueue(
            context: context,
            plan: plan,
            mediaType: mediaType,
            template: selectedTemplate,
            downloadSettings: snapshot
        )
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        dismiss()
    }
}

// MARK: - Format picker

struct FormatPickerView: View {
    let info: VideoInfo
    let preference: VideoPreference
    let maxResolution: Int
    @Binding var mediaType: MediaType
    @Binding var selectedPlan: DownloadPlan?

    @Environment(\.dismiss) private var dismiss

    private var videoPlans: [DownloadPlan] {
        FormatPlanner.videoPlans(for: info, preference: preference)
    }

    private var audioPlans: [DownloadPlan] {
        FormatPlanner.audioPlans(for: info)
    }

    private var plans: [DownloadPlan] {
        mediaType == .video ? videoPlans : audioPlans
    }

    private var suggestedVideo: DownloadPlan? {
        FormatPlanner.suggestedPlan(
            for: info, mediaType: .video, preference: preference, maxResolution: maxResolution
        )
    }

    private var suggestedPlan: DownloadPlan? {
        mediaType == .video ? suggestedVideo : audioPlans.first
    }

    private var suggestedID: String? { suggestedPlan?.id }

    private var otherPlans: [DownloadPlan] {
        guard let suggestedID else { return plans }
        return plans.filter { $0.id != suggestedID }
    }

    private var selectedID: String? { selectedPlan?.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                mediaHeader
                Picker("Media type", selection: $mediaType) {
                    Text("Video").tag(MediaType.video)
                    Text("Audio only").tag(MediaType.audio)
                }
                .pickerStyle(.segmented)
                .onChange(of: mediaType) { _, newValue in
                    let list = newValue == .video ? videoPlans : audioPlans
                    if let current = selectedPlan, list.contains(where: { $0.id == current.id }) {
                        return
                    }
                    selectedPlan = newValue == .video ? suggestedVideo : audioPlans.first
                    UISelectionFeedbackGenerator().selectionChanged()
                }

                if let suggested = suggestedPlan {
                    SectionHeader("Suggested", trailing: suggested.badge)
                    formatRow(suggested, isSuggested: true)
                }

                if !otherPlans.isEmpty {
                    SectionHeader(mediaType == .video ? "Other video formats" : "Other audio formats", trailing: "\(otherPlans.count)")
                    VStack(spacing: 9) {
                        ForEach(otherPlans) { plan in
                            formatRow(plan, isSuggested: false)
                        }
                    }
                }

                if plans.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(mediaType == .video ? "No compatible video formats" : "No audio-only formats")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(mediaType == .video
                             ? "Imbellis could not find an MP4 video or an MP4 + M4A pair that AVFoundation can mux. Try the other media type or update yt-dlp in Settings."
                             : "This link did not list an audio-only stream in a format this build can save.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .imbellisCard()
                }

                Text("Imbellis lists single-file MP4/WebM streams and FFmpeg merge pairs for MP4, WebM and MKV. WebM/VP9 + Opus is supported; choose “MP4 — H.264/AAC compatible” as the video container to transcode it into a Quick Look-playable file. HLS-only formats that yt-dlp cannot download as a plain file remain omitted.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .imbellisScreenBackground()
        .navigationTitle("Format selection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .onAppear {
            if selectedPlan == nil {
                selectedPlan = suggestedPlan
            }
        }
    }

    private var mediaHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteThumbnail(url: info.thumbnailURL, width: 112, height: 70, cornerRadius: 13)
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(3)
                Text(info.author)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                if let duration = DisplayFormat.duration(info.duration).nonEmpty {
                    Text(duration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .imbellisCard(padding: 12, radius: 18)
    }

    private func formatRow(_ plan: DownloadPlan, isSuggested: Bool) -> some View {
        let selected = selectedID == plan.id
        return Button {
            selectedPlan = plan
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(alignment: .top, spacing: 11) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(plan.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.leading)
                        if isSuggested {
                            TagBadge(text: "Suggested", tint: Theme.chipSelectedText)
                        }
                        Spacer(minLength: 0)
                    }
                    Text(plan.detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TagBadge(text: plan.badge)
                        Text(DisplayFormat.planSize(plan.sizeBytes, estimated: plan.isEstimatedSize))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 0)
                    }
                }
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary.opacity(0.7))
                    .padding(.top, 1)
            }
            .padding(14)
            .background(
                isSuggested ? (selected ? Theme.chipSelected : Theme.infoContainer) : (selected ? Theme.chipSelected.opacity(0.65) : Theme.surface),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? Theme.accent : Theme.outline.opacity(0.7), lineWidth: selected ? 1.6 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(plan.title). \(plan.detail)")
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }
}
