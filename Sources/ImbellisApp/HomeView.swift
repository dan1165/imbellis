import SwiftUI
import UIKit
import ImbellisCore

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(SettingsStore.self) private var settings
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL

    @State private var link = ""
    @State private var sheet: HomeSheet?
    @FocusState private var linkFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        if let task = app.activeTask {
                            ActiveDownloadStrip(
                                task: task,
                                activeCount: app.activeCount,
                                onPause: { app.pauseTask(task.id) },
                                onCancel: { app.cancelTask(task.id) }
                            )
                        }
                        linkField
                        analysisContent
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 170)
                }
                .scrollDismissesKeyboard(.interactively)

                floatingButtons
                    .padding(.trailing, 20)
                    .padding(.bottom, 20)
            }
            .imbellisScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $sheet) { activeSheet in
                sheetContent(activeSheet)
            }
            .onChange(of: app.pendingPresentation) { _, _ in
                presentPendingIfNeeded()
            }
            .onChange(of: router.tab) { _, _ in
                presentPendingIfNeeded()
            }
            .onChange(of: router.pendingURL) { _, pending in
                consumePendingURL(pending)
            }
            .onAppear {
                consumePendingURL(router.pendingURL)
                presentPendingIfNeeded()
            }
        }
    }

    // MARK: Header and link field

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Imbellis")
                .font(.appScreenTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(headerSubtitle)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private var headerSubtitle: String {
        if let task = app.activeTask {
            let prefix = app.activeCount > 1 ? "\(app.activeCount) downloads active — " : ""
            if task.state == .merging { return prefix + "Merging video and audio." }
            return app.activeCount > 1 ? "\(app.activeCount) downloads in progress." : "Download in progress — pause or cancel it below."
        }
        if app.isAnalyzing { return "Fetching media info…" }
        return "Videos, audio and playlists — powered by yt-dlp on this device."
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Video link")
                .font(.caption.weight(.medium))
                .foregroundStyle(linkFocused ? Theme.accent : Theme.textSecondary)
            HStack(alignment: .top, spacing: 8) {
                TextField("https://…", text: $link, axis: .vertical)
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1...4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($linkFocused)
                    .onSubmit { submitLink() }
                if !link.isEmpty {
                    Button {
                        link = ""
                        linkFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary.opacity(0.8))
                            .font(.body)
                    }
                    .accessibilityLabel("Clear link")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .imbellisGlass(
            RoundedRectangle(cornerRadius: 18, style: .continuous),
            tint: linkFocused ? Theme.accent.opacity(0.07) : Color.clear
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(linkFocused ? Theme.accent : Theme.outline.opacity(0.7), lineWidth: linkFocused ? 1.5 : 1)
        )
        .animation(.easeOut(duration: 0.16), value: linkFocused)
    }

    private var floatingButtons: some View {
        VStack(spacing: 14) {
            FABButton(systemImage: "doc.on.clipboard", accessibilityLabel: "Paste from clipboard") {
                pasteFromClipboard()
            }
            FABButton(
                systemImage: app.isAnalyzing ? "xmark" : "arrow.down",
                accessibilityLabel: app.isAnalyzing ? "Cancel fetching info" : "Fetch media info and download",
                isEnabled: app.isAnalyzing || !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                submitLink()
            }
        }
    }

    // MARK: Analysis content

    @ViewBuilder
    private var analysisContent: some View {
        switch app.analysis {
        case .idle:
            howItWorksCard
        case .loading(let url):
            HStack(spacing: 12) {
                ProgressView()
                    .tint(Theme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fetching media info…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(url)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button("Cancel") { app.cancelAnalysis() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            .imbellisCard(padding: 14)
        case .video(let info):
            let suggested = FormatPlanner.suggestedPlan(for: info, mediaType: .video, settings: settings.settings)
            let audio = FormatPlanner.suggestedPlan(for: info, mediaType: .audio, settings: settings.settings)
            VideoPreviewCard(
                info: info,
                suggested: suggested,
                audioPlan: audio,
                onDownload: {
                    let url = info.canonicalURL.isEmpty ? link : info.canonicalURL
                    sheet = .configure(.video(info, url: url))
                },
                onOpenSource: {
                    if let url = URL(string: info.canonicalURL) { openURL(url) }
                },
                onRemove: {
                    app.clearAnalysis()
                }
            )
        case .playlist(let playlist):
            PlaylistPreviewCard(
                playlist: playlist,
                onChoose: {
                    let url = playlist.webpageUrl.isEmpty ? link : playlist.webpageUrl
                    sheet = .playlist(playlist, sourceURL: url)
                },
                onRemove: {
                    app.clearAnalysis()
                }
            )
        case .batch(let batch):
            BatchPreviewCard(
                batch: batch,
                onChoose: {
                    sheet = .batch(batch)
                },
                onRemove: {
                    app.clearAnalysis()
                }
            )
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.error)
                    Text("Couldn't fetch this link")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Button {
                        app.clearAnalysis()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(6)
                    }
                    .accessibilityLabel("Dismiss error")
                }
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    submitLink()
                } label: {
                    Label("Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(ImbellisSecondaryButtonStyle(height: 42))
            }
            .imbellisCard()
        }
    }

    private var howItWorksCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "link.badge.plus")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                Text("Paste one or more links")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            Text("Imbellis supports playlists, video and audio.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .imbellisCard()
    }

    // MARK: Actions

    private func submitLink() {
        if app.isAnalyzing {
            app.cancelAnalysis()
            return
        }
        let raw = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            app.showBanner("Paste a link or several links first.", style: .info)
            return
        }
        linkFocused = false
        app.analyze(input: raw)
    }

    private func pasteFromClipboard() {
        guard let clipboard = UIPasteboard.general.string, !clipboard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            app.showBanner("The clipboard is empty.", style: .info)
            return
        }
        let links = URLTools.extractAllURLs(from: clipboard)
        if links.count > 1 {
            link = clipboard
            linkFocused = false
            app.showBanner("Pasted \(links.count) links", style: .info)
        } else if let extracted = links.first {
            link = extracted
            linkFocused = false
        } else {
            link = clipboard
            app.showBanner("Pasted the clipboard, but it doesn't contain a link.", style: .error)
        }
    }

    private func presentPendingIfNeeded() {
        guard app.pendingPresentation, router.tab == .home, sheet == nil else { return }
        switch app.analysis {
        case .video(let info):
            let url = info.canonicalURL.isEmpty ? link : info.canonicalURL
            sheet = .configure(.video(info, url: url))
            app.pendingPresentation = false
        case .playlist(let playlist):
            let url = playlist.webpageUrl.isEmpty ? link : playlist.webpageUrl
            sheet = .playlist(playlist, sourceURL: url)
            app.pendingPresentation = false
        case .batch(let batch):
            sheet = .batch(batch)
            app.pendingPresentation = false
        default:
            break
        }
    }

    private func consumePendingURL(_ pending: String?) {
        guard let pending, !pending.isEmpty else { return }
        router.pendingURL = nil
        link = pending
        if sheet != nil {
            sheet = nil
        }
        linkFocused = false
        app.analyze(input: pending)
    }

    @ViewBuilder
    private func sheetContent(_ activeSheet: HomeSheet) -> some View {
        switch activeSheet {
        case .playlist(let playlist, let sourceURL):
            PlaylistSheet(playlist: playlist, sourceURL: sourceURL) { indices in
                let context = DownloadContext.playlist(playlist, url: sourceURL, selectedItems: indices)
                // Dismiss the selection sheet first, then present the configure
                // sheet once UIKit has finished the dismissal transition.
                sheet = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                    sheet = .configure(context)
                }
            }
        case .configure(let context):
            DownloadSheet(context: context)
        case .batch(let batch):
            BatchSheet(batch: batch)
        }
    }
}

// MARK: - Active download strip

struct ActiveDownloadStrip: View {
    let task: DownloadTask
    let activeCount: Int
    let onPause: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                RemoteThumbnail(url: task.thumbnailURL, width: 68, height: 46, cornerRadius: 11)
                VStack(alignment: .leading, spacing: 3) {
                    Text(activeCount > 1 ? "\(activeCount) active · \(task.title)" : task.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(task.stage)
                            .lineLimit(1)
                        if let speed = DisplayFormat.speed(task.speedBytesPerSecond).nonEmpty {
                            Text("· \(speed)")
                        }
                        if let eta = DisplayFormat.eta(task.etaSeconds).nonEmpty {
                            Text("· \(eta) left")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                if task.state == .downloading {
                    Button(action: onPause) {
                        Image(systemName: "pause.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityLabel("Pause download")
                    Button(action: onCancel) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityLabel("Cancel download")
                }
            }
            ProgressView(value: min(max(task.progress, 0), 1))
                .progressViewStyle(.linear)
                .tint(Theme.accent)
        }
        .imbellisCard(padding: 12, radius: 18)
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Video preview

struct VideoPreviewCard: View {
    let info: VideoInfo
    let suggested: DownloadPlan?
    let audioPlan: DownloadPlan?
    let onDownload: () -> Void
    let onOpenSource: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ZStack(alignment: .bottomTrailing) {
                RemoteThumbnail(url: info.thumbnailURL, width: nil, height: 190, cornerRadius: 16)
                HStack(spacing: 6) {
                    if !info.extractorLabel.isEmpty {
                        TagBadge(text: info.extractorLabel.uppercased(), tint: .white, background: Color.black.opacity(0.62))
                    }
                    if info.liveStatus == "is_live" || info.liveStatus == "is_upcoming" {
                        TagBadge(text: "LIVE", tint: .white, background: Color.red.opacity(0.85))
                    }
                }
                .padding(10)
                if let duration = DisplayFormat.duration(info.duration).nonEmpty {
                    TagBadge(text: duration, tint: .white, background: Color.black.opacity(0.7))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .padding(10)
                .accessibilityLabel("Remove preview")
            }

            Text(info.title)
                .font(.appCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(info.author)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                if let views = info.viewCount, views > 0 {
                    Text("· \(DisplayFormat.compactCount(views)) views")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if !info.description.isEmpty {
                Text(info.description)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let plan = suggested {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Suggested for this iPhone")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Text(plan.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(plan.detail) · \(DisplayFormat.planSize(plan.sizeBytes, estimated: plan.isEstimatedSize))")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Theme.infoContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                    Text("No downloadable formats were found for this link. Try updating yt-dlp in Settings.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(Theme.warningContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            HStack(spacing: 10) {
                Button(action: onDownload) {
                    Label("Configure & download", systemImage: "arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ImbellisPrimaryButtonStyle())
                .disabled(suggested == nil && audioPlan == nil)

                Button(action: onOpenSource) {
                    Image(systemName: "safari")
                        .font(.body.weight(.semibold))
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(ImbellisSecondaryButtonStyle())
                .accessibilityLabel("Open source page")
            }
        }
        .imbellisCard(padding: 14, radius: 24)
    }
}

// MARK: - Playlist preview

struct PlaylistPreviewCard: View {
    let playlist: PlaylistInfo
    let onChoose: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ZStack(alignment: .bottomLeading) {
                RemoteThumbnail(
                    url: playlist.entries.first?.thumbnailURL,
                    width: nil, height: 170, cornerRadius: 16
                )
                HStack(spacing: 6) {
                    TagBadge(text: "PLAYLIST", tint: .white, background: Color.black.opacity(0.65))
                    TagBadge(text: "\(playlist.playlistCount) items", tint: .white, background: Color.black.opacity(0.65))
                }
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .padding(10)
                .accessibilityLabel("Remove preview")
            }

            Text(playlist.title)
                .font(.appCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3)
            Text(playlist.author)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(playlist.entries.prefix(3).enumerated()), id: \.element.id) { index, entry in
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(index + 1)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 18, alignment: .leading)
                        Text(entry.title)
                            .font(.footnote)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let duration = DisplayFormat.duration(entry.duration).nonEmpty {
                            Text(duration)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                if playlist.entries.count > 3 {
                    Text("+ \(playlist.entries.count - 3) more loaded")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if playlist.isTruncated {
                    Text("Showing the first \(playlist.entries.count) of \(playlist.playlistCount) items. Increase the playlist scan limit in Settings if needed.")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(Theme.surfaceHigh.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button(action: onChoose) {
                Label("Choose items & download", systemImage: "checklist")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ImbellisPrimaryButtonStyle())
        }
        .imbellisCard(padding: 14, radius: 24)
    }
}
