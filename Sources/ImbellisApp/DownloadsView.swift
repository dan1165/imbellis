import SwiftUI
import QuickLook
import UIKit
import ImbellisCore

struct FilePreviewItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct DocumentPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

private enum DownloadFilter: String, CaseIterable, Identifiable {
    case all, active, paused, saved, failed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .active: return "Active"
        case .paused: return "Paused"
        case .saved: return "Saved"
        case .failed: return "Failed"
        }
    }
}

private struct PendingFileDeletion: Identifiable {
    let id = UUID()
    let relativePath: String
    let title: String
}

struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @State private var filter: DownloadFilter = .all
    @State private var previewItem: FilePreviewItem?
    @State private var deleteTarget: PendingFileDeletion?
    @State private var showDeleteDialog = false
    @State private var showDeleteAllDialog = false
    @State private var showCancelAllDialog = false

    private var queueTasks: [DownloadTask] {
        let queue = app.tasks.filter { $0.state == .queued || $0.isActive || $0.state == .paused }
        let active = queue.filter(\.isActive)
        let paused = queue.filter { $0.state == .paused }
        let waiting = queue.filter { $0.state == .queued }
        switch filter {
        case .active: return active
        case .paused: return paused
        case .all: return active + paused + waiting
        default: return []
        }
    }

    private var queueCount: Int {
        app.tasks.filter { $0.state == .queued || $0.isActive || $0.state == .paused }.count
    }

    private var failedTasks: [DownloadTask] {
        app.tasks.reversed().filter { $0.state == .failed || $0.state == .canceled }
    }

    private func isRepresentedInSaved(_ task: DownloadTask) -> Bool {
        guard task.state == .completed, !task.privateMode else { return false }
        return task.files.contains { file in
            app.library.contains { $0.relativePath == file.relativePath }
        }
    }

    private var historyTasks: [DownloadTask] {
        app.tasks.reversed().filter { task in
            task.state == .failed
                || task.state == .canceled
                || (task.state == .completed && !isRepresentedInSaved(task))
        }
    }

    private var historyTasksToShow: [DownloadTask] {
        filter == .failed ? failedTasks : historyTasks
    }

    private var savedEntries: [LibraryEntry] { app.library }

    private var savedBytes: Int64 {
        app.library.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    private var hasFinishedTasks: Bool {
        !historyTasks.isEmpty
    }

    private var hasFailedTasks: Bool {
        app.tasks.contains { $0.state == .failed || $0.state == .canceled }
    }

    private var hasDownloadedFiles: Bool {
        !app.library.isEmpty || app.tasks.contains { !$0.files.isEmpty }
    }

    private var showQueue: Bool { filter == .all || filter == .active || filter == .paused }
    private var showSaved: Bool { filter == .all || filter == .saved }
    private var showHistory: Bool { filter == .all || filter == .failed }

    private var isEmptyForFilter: Bool {
        switch filter {
        case .all: return queueCount == 0 && savedEntries.isEmpty && historyTasks.isEmpty
        case .active: return app.activeCount == 0
        case .paused: return app.pausedCount == 0
        case .saved: return savedEntries.isEmpty
        case .failed: return failedTasks.isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    filterBar
                    if isEmptyForFilter {
                        emptyState
                    } else {
                        if showQueue && !queueTasks.isEmpty {
                            VStack(alignment: .leading, spacing: 13) {
                                SectionHeader("Queue", trailing: "\(queueTasks.count)")
                                ForEach(queueTasks) { task in
                                    DownloadTaskCard(
                                        task: task,
                                        onPause: { app.pauseTask(task.id) },
                                        onResume: { app.resumeTask(task.id) },
                                        onCancel: { app.cancelTask(task.id) },
                                        onRetry: { app.retryTask(task.id) },
                                        onRemove: { app.removeTask(task.id) },
                                        onPreview: { url in previewItem = FilePreviewItem(url: url) },
                                        onDeleteFile: { url in requestDeletion(url: url, title: task.title) }
                                    )
                                }
                            }
                        }

                        if showSaved && !savedEntries.isEmpty {
                            VStack(alignment: .leading, spacing: 13) {
                                SectionHeader("Saved media", trailing: "\(savedEntries.count) · \(DisplayFormat.bytes(savedBytes))")
                                ForEach(savedEntries) { entry in
                                    SavedMediaCard(
                                        entry: entry,
                                        fileExists: app.fileExists(for: entry),
                                        onPreview: {
                                            previewItem = FilePreviewItem(url: app.fileURL(for: entry))
                                        },
                                        onDeleteFile: {
                                            requestDeletion(relativePath: entry.relativePath, title: entry.title)
                                        }
                                    )
                                }
                            }
                        }

                        if showHistory && !historyTasksToShow.isEmpty {
                            VStack(alignment: .leading, spacing: 13) {
                                SectionHeader(
                                    filter == .failed ? "Failed and canceled" : "History",
                                    trailing: "\(historyTasksToShow.count)"
                                )
                                ForEach(historyTasksToShow) { task in
                                    DownloadTaskCard(
                                        task: task,
                                        onPause: { app.pauseTask(task.id) },
                                        onResume: { app.resumeTask(task.id) },
                                        onCancel: { app.cancelTask(task.id) },
                                        onRetry: { app.retryTask(task.id) },
                                        onRemove: { app.removeTask(task.id) },
                                        onPreview: { url in previewItem = FilePreviewItem(url: url) },
                                        onDeleteFile: { url in requestDeletion(url: url, title: task.title) }
                                    )
                                }
                            }
                        }

                        if filter == .all || filter == .saved {
                            Text("Files are stored in Files › On My iPhone › Imbellis. Deleting a file also removes matching subtitle and thumbnail sidecars.")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 4)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .imbellisScreenBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            app.pauseAllActive()
                        } label: {
                            Label("Pause active downloads", systemImage: "pause.circle")
                        }
                        .disabled(app.activeCount == 0)
                        Button {
                            app.resumeAllPaused()
                        } label: {
                            Label("Resume paused downloads", systemImage: "play.circle")
                        }
                        .disabled(app.pausedCount == 0)
                        Button {
                            app.retryAllFailed()
                        } label: {
                            Label("Retry failed downloads", systemImage: "arrow.clockwise")
                        }
                        .disabled(!hasFailedTasks)
                        Divider()
                        Button {
                            app.cancelQueuedTasks()
                        } label: {
                            Label("Cancel queued downloads", systemImage: "xmark.circle")
                        }
                        .disabled(app.queuedCount == 0)
                        Button(role: .destructive) {
                            showCancelAllDialog = true
                        } label: {
                            Label("Cancel all active downloads…", systemImage: "stop.circle")
                        }
                        .disabled(app.activeCount == 0)
                        Button {
                            app.clearFinishedTasks()
                        } label: {
                            Label("Clear finished history", systemImage: "clock.arrow.circlepath")
                        }
                        .disabled(!hasFinishedTasks)
                        Divider()
                        Button(role: .destructive) {
                            showDeleteAllDialog = true
                        } label: {
                            Label("Delete all saved files…", systemImage: "trash")
                        }
                        .disabled(!hasDownloadedFiles)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .accessibilityLabel("Download options")
                }
            }
            .sheet(item: $previewItem) { item in
                NavigationStack {
                    DocumentPreview(url: item.url)
                        .ignoresSafeArea()
                        .navigationTitle(item.url.lastPathComponent)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { previewItem = nil }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                }
                .preferredColorScheme(app.settingsStore.settings.theme.colorScheme)
            }
            .confirmationDialog(
                "Delete this file?",
                isPresented: $showDeleteDialog,
                titleVisibility: .visible,
                presenting: deleteTarget
            ) { target in
                Button("Delete “\(target.title)”", role: .destructive) {
                    app.deleteDownloadedFile(relativePath: target.relativePath)
                }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("“\(target.title)” and any matching subtitle or thumbnail files will be removed from this iPhone. This cannot be undone.")
            }
            .confirmationDialog(
                "Delete all saved files?",
                isPresented: $showDeleteAllDialog,
                titleVisibility: .visible
            ) {
                Button("Delete all saved files", role: .destructive) {
                    app.deleteAllDownloadedFiles()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All downloaded media and matching sidecar files will be removed from this iPhone. This cannot be undone.")
            }
            .confirmationDialog(
                "Cancel all active downloads?",
                isPresented: $showCancelAllDialog,
                titleVisibility: .visible
            ) {
                Button("Cancel all active downloads", role: .destructive) {
                    app.cancelAllActive()
                }
                Button("Keep downloading", role: .cancel) {}
            } message: {
                Text("Partial files for active downloads will be removed.")
            }
        }
    }

    private func requestDeletion(url: URL, title: String) {
        requestDeletion(relativePath: Paths.relativeToDocuments(url), title: title)
    }

    private func requestDeletion(relativePath: String, title: String) {
        deleteTarget = PendingFileDeletion(relativePath: relativePath, title: title)
        showDeleteDialog = true
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Downloads")
                .font(.appScreenTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(queueSummary)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.top, 2)
    }

    private var queueSummary: String {
        var parts: [String] = []
        let active = app.activeCount
        let queued = app.queuedCount
        if active > 1 {
            parts.append("\(active) downloads in progress")
        } else if active == 1 {
            parts.append("1 download in progress")
        }
        if app.pausedCount > 0 {
            parts.append("\(app.pausedCount) paused")
        }
        if queued > 0 {
            parts.append("\(queued) queued")
        }
        if !savedEntries.isEmpty {
            parts.append("\(savedEntries.count == 1 ? "1 saved file" : "\(savedEntries.count) saved files") · \(DisplayFormat.bytes(savedBytes))")
        }
        return parts.isEmpty ? "Nothing downloaded yet." : parts.joined(separator: " · ")
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(DownloadFilter.allCases) { item in
                    let count = count(for: item)
                    ChipButton(title: count > 0 ? "\(item.title) \(count)" : item.title, isSelected: filter == item) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            filter = item
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func count(for filter: DownloadFilter) -> Int {
        switch filter {
        case .all: return queueCount + savedEntries.count + historyTasks.count
        case .active: return app.activeCount
        case .paused: return app.pausedCount
        case .saved: return savedEntries.count
        case .failed: return failedTasks.count
        }
    }

    private var emptyState: some View {
        let icon: String
        let title: String
        let message: String
        switch filter {
        case .all:
            icon = "arrow.down.circle"
            title = "No downloads yet"
            message = "Paste a video or playlist link on the Home tab, choose a format, and it will appear here."
        case .active:
            icon = "arrow.down.circle"
            title = "No active downloads"
            message = "Downloads that are running will appear here."
        case .paused:
            icon = "pause.circle"
            title = "No paused downloads"
            message = "Paused downloads appear here so you can resume them."
        case .saved:
            icon = "folder"
            title = "No saved media"
            message = "Completed downloads will be listed here with preview, share and delete controls."
        case .failed:
            icon = "checkmark.circle"
            title = "No failed downloads"
            message = "Failed and canceled items will appear here so you can retry them."
        }
        return VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 46)
        .padding(.horizontal, 24)
        .imbellisCard(padding: 18, radius: 24)
    }
}

// MARK: - Saved media card

struct SavedMediaCard: View {
    let entry: LibraryEntry
    let fileExists: Bool
    let onPreview: () -> Void
    let onDeleteFile: () -> Void

    private var fileURL: URL {
        Paths.absoluteURL(forDocumentRelative: entry.relativePath)
    }

    private var typeLabel: String {
        entry.fileExtension.isEmpty ? entry.mediaType.rawValue.uppercased() : entry.fileExtension.uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    RemoteThumbnail(url: entry.thumbnailURL, width: 122, height: 76, cornerRadius: 14)
                    if let duration = DisplayFormat.duration(entry.duration).nonEmpty {
                        Text(duration)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 4))
                            .padding(5)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.title)
                        .font(.appCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(entry.authorLabel)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        TagBadge(text: entry.extractor.uppercased(), tint: Theme.chipSelectedText)
                        TagBadge(text: typeLabel, tint: Theme.textSecondary, background: Theme.surfaceHigh)
                    }
                    if !fileExists {
                        TagBadge(text: "FILE MISSING", tint: Theme.error, background: Theme.errorContainer)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if fileExists { onPreview() }
            }

            HStack(spacing: 7) {
                Text("\(entry.fileExtension.uppercased()) · \(DisplayFormat.bytes(entry.byteSize)) · \(DisplayFormat.relativeDate(entry.createdAt))")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let link = URL(string: entry.sourceURL), !entry.sourceURL.isEmpty {
                    Link(destination: link) {
                        Label("Source", systemImage: "safari")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    if fileExists { onPreview() }
                } label: {
                    Label("Preview", systemImage: "play.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(ImbellisPrimaryButtonStyle(height: 40))
                .disabled(!fileExists)
                .opacity(fileExists ? 1 : 0.45)

                if fileExists {
                    ShareLink(item: fileURL) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(ImbellisSecondaryButtonStyle(height: 40))
                }

                Button(role: .destructive) {
                    onDeleteFile()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.error)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Theme.errorContainer, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .imbellisCard(padding: 13, radius: 22)
    }
}

// MARK: - Task card

struct DownloadTaskCard: View {
    let task: DownloadTask
    let onPause: () -> Void
    let onResume: () -> Void
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onRemove: () -> Void
    let onPreview: (URL) -> Void
    let onDeleteFile: (URL) -> Void

    @State private var showLogs = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            topRow

            switch task.state {
            case .queued:
                queuedBody
            case .downloading, .merging:
                activeBody
            case .paused:
                pausedBody
            case .completed:
                completedBody
            case .failed:
                failedBody
            case .canceled:
                canceledBody
            }

            if !task.logs.isEmpty {
                logsDisclosure
            }
        }
        .imbellisCard(padding: 14, radius: 22)
    }

    private var topRow: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack(alignment: .bottomTrailing) {
                RemoteThumbnail(url: task.thumbnailURL, width: 98, height: 64, cornerRadius: 13)
                if let duration = DisplayFormat.duration(task.sourceInfo?.duration).nonEmpty, task.kind == .video || task.kind == .audio {
                    Text(duration)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.appCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(task.displayAuthor)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    TagBadge(text: kindLabel, tint: Theme.chipSelectedText)
                    if task.privateMode {
                        TagBadge(text: "PRIVATE", tint: Theme.warning, background: Theme.warningContainer)
                    }
                }
            }
            Spacer(minLength: 4)
            stateBadge
        }
    }

    private var kindLabel: String {
        switch task.kind {
        case .video: return "VIDEO"
        case .audio: return "AUDIO"
        case .playlist: return task.mediaType == .audio ? "PLAYLIST · AUDIO" : "PLAYLIST"
        case .command: return "COMMAND"
        }
    }

    @ViewBuilder
    private var stateBadge: some View {
        switch task.state {
        case .queued:
            TagBadge(text: "QUEUED", tint: Theme.textSecondary, background: Theme.surfaceHigh)
        case .downloading:
            TagBadge(text: "\(Int((task.progress * 100).rounded()))%")
        case .merging:
            TagBadge(text: "MERGING", tint: Theme.warning, background: Theme.warningContainer)
        case .paused:
            TagBadge(text: "PAUSED", tint: Theme.warning, background: Theme.warningContainer)
        case .completed:
            TagBadge(text: "DONE", tint: Theme.success, background: Theme.successContainer)
        case .failed:
            TagBadge(text: "FAILED", tint: Theme.error, background: Theme.errorContainer)
        case .canceled:
            TagBadge(text: "CANCELED", tint: Theme.textSecondary, background: Theme.surfaceHigh)
        }
    }

    // MARK: State bodies

    private var queuedBody: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock")
                .foregroundStyle(Theme.textSecondary)
            Text(task.stage)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Button {
                onPause()
            } label: {
                Image(systemName: "pause.circle")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Pause queued download")
            Button("Remove") { onRemove() }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
        }
    }

    private var activeBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if task.state == .merging {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                }
                Text(task.stage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if task.state == .downloading {
                    Button("Pause") { onPause() }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                Button("Cancel") { onCancel() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.error)
            }
            ProgressView(value: min(max(task.progress, 0), 1))
                .progressViewStyle(.linear)
                .tint(Theme.accent)
            HStack(spacing: 10) {
                if task.state == .downloading {
                    if task.downloadedBytes > 0 {
                        Text(byteProgressText)
                    }
                    if let speed = DisplayFormat.speed(task.speedBytesPerSecond).nonEmpty {
                        Text("· \(speed)")
                    }
                    if let eta = DisplayFormat.eta(task.etaSeconds).nonEmpty {
                        Text("· \(eta) left")
                    }
                } else {
                    Text("Merging video and audio…")
                }
                Spacer(minLength: 0)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
        }
    }

    private var pausedBody: some View {
        VStack(alignment: .leading, spacing: 9) {
            if task.progress > 0 {
                ProgressView(value: min(max(task.progress, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(Theme.warning)
            }
            HStack(spacing: 10) {
                if task.downloadedBytes > 0 {
                    Text(byteProgressText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    onResume()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(ImbellisSecondaryButtonStyle(height: 36))

                Button(role: .destructive) {
                    onRemove()
                } label: {
                    Image(systemName: "trash")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.error)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Remove paused download")
            }
        }
    }

    private var byteProgressText: String {
        let downloaded = DisplayFormat.bytes(task.downloadedBytes)
        if let total = task.totalBytes, total > 0 {
            return "\(downloaded) / \(DisplayFormat.bytes(total))"
        }
        return downloaded
    }

    private var failedBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = task.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.error)
                        .padding(.top, 2)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.errorContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            HStack(spacing: 10) {
                Button {
                    onRetry()
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .buttonStyle(ImbellisSecondaryButtonStyle(height: 40))

                Button(role: .destructive) {
                    onRemove()
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.error)
                .padding(.horizontal, 6)
                Spacer()
            }
        }
    }

    private var canceledBody: some View {
        HStack(spacing: 10) {
            Text("Canceled.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Button {
                onRetry()
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(ImbellisSecondaryButtonStyle(height: 38))

            Button(role: .destructive) {
                onRemove()
            } label: {
                Image(systemName: "trash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.error)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Remove")
        }
    }

    private var completedBody: some View {
        VStack(alignment: .leading, spacing: 9) {
            if task.files.isEmpty {
                HStack {
                    Text(task.kind == .command ? "Finished without a file." : "Completed.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Remove from list") { onRemove() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                ForEach(task.files) { file in
                    let url = Paths.absoluteURL(forDocumentRelative: file.relativePath)
                    HStack(spacing: 10) {
                        Image(systemName: iconName(for: url))
                            .font(.body)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.fileName)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(2)
                            Text(DisplayFormat.bytes(file.byteSize))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            onPreview(url)
                        } label: {
                            Image(systemName: "play.rectangle")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Preview \(file.fileName)")
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Share \(file.fileName)")
                        Button(role: .destructive) {
                            onDeleteFile(url)
                        } label: {
                            Image(systemName: "trash")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Theme.error)
                                .frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Delete \(file.fileName)")
                    }
                    .padding(9)
                    .background(Theme.surfaceHigh.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                HStack {
                    if let finishedAt = task.finishedAt {
                        Text("Saved \(DisplayFormat.relativeDate(finishedAt))")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button("Remove from list") { onRemove() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private var logsDisclosure: some View {
        DisclosureGroup(isExpanded: $showLogs) {
            ScrollView {
                Text(task.logs.joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(maxHeight: 150)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 8)
        } label: {
            Text(showLogs ? "Hide logs" : "Show logs (\(task.logs.count))")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.textSecondary)
        }
        .tint(Theme.textSecondary)
    }

    private func iconName(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v", "mov", "mkv", "webm": return "film"
        case "m4a", "mp3", "aac", "opus", "ogg", "flac", "wav": return "music.note"
        case "jpg", "jpeg", "png", "webp", "gif": return "photo"
        case "vtt", "srt", "ass", "lrc": return "captions.bubble"
        default: return "doc"
        }
    }
}
