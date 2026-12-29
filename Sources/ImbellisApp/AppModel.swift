import Foundation
import Observation
import UIKit
import ImbellisCore

@MainActor
@Observable
final class AppModel {
    let settingsStore = SettingsStore()
    let ytdlp = YtdlpManager()
    let appUpdate = AppUpdateManager()

    var tasks: [DownloadTask] = []
    var library: [LibraryEntry] = []
    var templates: [CommandTemplate] = []
    var cookieProfiles: [CookieProfile] = []

    var analysis: AnalysisState = .idle
    /// Changes whenever a new result (or loading state) should be presented.
    var analysisToken = UUID()
    /// Set when an analysis result wants its sheet shown on the Home tab.
    var pendingPresentation = false
    var banner: Banner?
    private(set) var activeTaskIDs = Set<UUID>()
    private(set) var isBootstrapped = false

    enum StopRequest {
        case cancel
        case pause
    }

    private var bannerTask: Task<Void, Never>?
    private var batchAnalysisTask: Task<Void, Never>?
    private var analysisRequestID = UUID()
    private var activeAnalysisRequestID: String?
    private var pendingStop: [UUID: StopRequest] = [:]
    private var removeAfterCancel = Set<UUID>()
    private var activeWorkTasks: [UUID: Task<Void, Never>] = [:]
    private var mergeTasks: [UUID: Task<Void, Never>] = [:]
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundSucceeded = false

    // MARK: Computed helpers

    var settings: ImbellisSettings { settingsStore.settings }
    var activeTask: DownloadTask? { tasks.first(where: \.isActive) }
    var pausedCount: Int { tasks.filter { $0.state == .paused }.count }
    var activeCount: Int { tasks.filter(\.isActive).count }
    var queuedCount: Int { tasks.filter { $0.state == .queued }.count }
    var hasActiveDownload: Bool { tasks.contains(where: \.isActive) }
    var isAnalyzing: Bool { analysis.isLoading }

    func task(id: UUID) -> DownloadTask? {
        tasks.first { $0.id == id }
    }

    // MARK: Launch

    func bootstrap() async {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        loadStores()
        BackgroundExecutionCoordinator.shared.registerIfNeeded()
        await ytdlp.refreshInstalled()
        if ytdlp.activeVersion.isEmpty {
            // The embedded runtime failed to report a version; still try an update
            // (and surface any error in Settings) before starting the queue.
            await ytdlp.update(force: true, channel: settingsStore.settings.ytdlpChannel, automatic: true)
        } else {
            await ytdlp.autoUpdateIfNeeded(settings: settingsStore.settings)
        }
        startNextIfNeeded()
        Task { [weak self] in
            await self?.appUpdate.check(silent: true)
        }
    }

    private func loadStores() {
        let fm = FileManager.default
        tasks = JSONFile.load([DownloadTask].self, from: Paths.tasksFile) ?? []
        library = (JSONFile.load([LibraryEntry].self, from: Paths.libraryFile) ?? []).filter {
            fm.fileExists(atPath: Paths.absoluteURL(forDocumentRelative: $0.relativePath).path)
        }
        if let savedTemplates = JSONFile.load([CommandTemplate].self, from: Paths.templatesFile) {
            templates = savedTemplates
        } else {
            templates = CommandTemplate.starterTemplates
            saveTemplates()
        }
        cookieProfiles = JSONFile.load([CookieProfile].self, from: Paths.cookiesIndexFile) ?? []
        // The session is new: any task that was mid-flight when the app stopped is
        // marked interrupted. Queued tasks resume in order.
        var changed = false
        for index in tasks.indices where tasks[index].state == .downloading || tasks[index].state == .merging {
            tasks[index].state = .failed
            tasks[index].stage = "Interrupted"
            tasks[index].errorMessage = "Interrupted when Imbellis closed. Tap Retry to continue."
            tasks[index].finishedAt = Date()
            tasks[index].speedBytesPerSecond = nil
            tasks[index].etaSeconds = nil
            changed = true
        }
        if changed { saveTasks() }
        // Drop selection references to cookie profiles that no longer exist.
        if let id = settingsStore.settings.cookieProfileID, !cookieProfiles.contains(where: { $0.id == id }) {
            settingsStore.settings.cookieProfileID = nil
        }
        // Never auto-import a download archive file that doesn't exist yet.
        if settingsStore.settings.cookiesEnabled, activeCookiesPath() == nil {
            settingsStore.settings.cookiesEnabled = false
        }
    }

    func persistNow() {
        saveTasks()
        saveLibrary()
    }

    // MARK: Banner

    func showBanner(_ text: String, style: BannerStyle = .info) {
        let newBanner = Banner(text: text, style: style)
        banner = newBanner
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_200_000_000)
            guard !Task.isCancelled else { return }
            if self?.banner?.id == newBanner.id {
                self?.banner = nil
            }
        }
    }

    func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
    }

    // MARK: Analysis

    func analyze(input: String) {
        if analysis.isLoading {
            showBanner("Already fetching media info. Cancel it first to try another link.", style: .info)
            return
        }
        let extracted = URLTools.extractAllURLs(from: input)
        if extracted.count > 1 {
            analyzeBatch(urls: extracted)
            return
        }
        guard let url = extracted.first ?? URLTools.normalize(input)?.absoluteString else {
            showBanner("Enter a valid video or playlist link (http or https).", style: .error)
            return
        }
        let token = UUID()
        analysisRequestID = token
        activeAnalysisRequestID = token.uuidString
        pendingPresentation = false
        analysis = .loading(url)
        analysisToken = UUID()

        let options = settingsStore.settings.hostOptions(cookiesPath: activeCookiesPath(), archivePath: nil)
        Task { [weak self] in
            let event = await PythonClient.shared.request([
                "action": "analyze",
                "requestId": token.uuidString,
                "url": url,
                "options": options,
            ])
            self?.finishAnalysis(event, token: token)
        }
    }

    /// Resolves several pasted links in order and presents a batch sheet.
    private func analyzeBatch(urls: [String]) {
        let token = UUID()
        analysisRequestID = token
        pendingPresentation = false
        analysis = .loading("Resolving \(urls.count) links…")
        analysisToken = UUID()
        batchAnalysisTask?.cancel()
        batchAnalysisTask = Task { [weak self] in
            guard let self else { return }
            var items: [BatchItem] = []
            var failures: [String] = []
            for url in urls {
                if Task.isCancelled { return }
                guard self.analysisRequestID == token else { return }
                let requestID = UUID().uuidString
                self.activeAnalysisRequestID = requestID
                let options = self.settingsStore.settings.hostOptions(cookiesPath: self.activeCookiesPath(), archivePath: nil)
                let event = await PythonClient.shared.request([
                    "action": "analyze",
                    "requestId": requestID,
                    "url": url,
                    "options": options,
                ])
                guard self.analysisRequestID == token, !Task.isCancelled else { return }
                if event.type == "result" {
                    if event.kind == "video", let video = event.video {
                        items.append(BatchItem(url: url, video: video, playlist: nil))
                    } else if let playlist = event.playlist {
                        items.append(BatchItem(url: url, video: nil, playlist: playlist))
                    } else {
                        failures.append(url)
                    }
                } else {
                    failures.append("\(url): \(event.message ?? "Could not fetch media info.")")
                }
            }
            guard self.analysisRequestID == token else { return }
            self.activeAnalysisRequestID = nil
            self.batchAnalysisTask = nil
            if items.isEmpty {
                let message = failures.first ?? "Could not fetch media info for these links."
                self.analysis = .failed(message)
                self.showBanner(message, style: .error)
            } else {
                self.analysis = .batch(BatchAnalysis(items: items, failures: failures))
                self.pendingPresentation = true
            }
            self.analysisToken = UUID()
        }
    }

    func cancelAnalysis() {
        guard analysis.isLoading else { return }
        let requestID = activeAnalysisRequestID
        batchAnalysisTask?.cancel()
        batchAnalysisTask = nil
        activeAnalysisRequestID = nil
        analysisRequestID = UUID()
        analysis = .idle
        if let requestID {
            PythonClient.shared.cancel(requestID: requestID, mode: .cancel)
        }
    }

    func clearAnalysis() {
        if analysis.isLoading { cancelAnalysis(); return }
        batchAnalysisTask?.cancel()
        batchAnalysisTask = nil
        activeAnalysisRequestID = nil
        analysis = .idle
    }

    private func finishAnalysis(_ event: HostEvent, token: UUID) {
        guard analysisRequestID == token else { return }
        activeAnalysisRequestID = nil
        switch event.type {
        case "result":
            if event.kind == "video", let video = event.video {
                analysis = .video(video)
                pendingPresentation = true
            } else if let playlist = event.playlist {
                analysis = .playlist(playlist)
                pendingPresentation = true
            } else {
                analysis = .failed("The analyzer returned an unexpected result.")
                pendingPresentation = false
                showBanner("The analyzer returned an unexpected result.", style: .error)
            }
        case "error":
            let message = event.message ?? "Could not fetch media info."
            analysis = .failed(message)
            showBanner(message, style: .error)
        default:
            let message = "The analyzer stopped unexpectedly."
            analysis = .failed(message)
            showBanner(message, style: .error)
        }
        analysisToken = UUID()
    }

    // MARK: Enqueue and task execution

    /// Adds one or more tasks to the queue. Standard playlist downloads become
    /// one task per selected item (like Imbellis's per-item playlist download), so
    /// each item gets its own progress, history entry, retry and cancellation.
    /// Custom command templates run once against the playlist URL.
    @discardableResult
    func enqueue(
        context: DownloadContext,
        plan: DownloadPlan,
        mediaType: MediaType,
        template: CommandTemplate?,
        downloadSettings: ImbellisSettings
    ) -> [DownloadTask] {
        let chosenIndices: [Int] = {
            guard context.isPlaylist else { return [] }
            return downloadSettings.downloadPlaylist
                ? context.selectedPlaylistItems
                : Array(context.selectedPlaylistItems.prefix(1))
        }()

        // Standard playlist downloads: split into item tasks when every chosen
        // entry has a usable URL from the flat playlist analysis.
        if template == nil, let playlist = context.playlist, !chosenIndices.isEmpty {
            var items: [(PlaylistEntryInfo, String)] = []
            var allResolved = true
            for index in chosenIndices {
                guard index >= 1, index <= playlist.entries.count else { allResolved = false; break }
                let entry = playlist.entries[index - 1]
                if let url = URLTools.normalize(entry.url) {
                    items.append((entry, url.absoluteString))
                } else {
                    allResolved = false
                    break
                }
            }
            if allResolved, !items.isEmpty {
                var created: [DownloadTask] = []
                let folder = downloadSettings.subdirectoryPlaylistTitle ? playlist.title : nil
                for (entry, entryURL) in items {
                    let itemPlan = FormatPlanner.autoPlan(
                        mediaType: mediaType,
                        preference: downloadSettings.videoPreference,
                        maxResolution: downloadSettings.maxResolution
                    )
                    let task = DownloadTask(
                        url: entryURL,
                        kind: mediaType == .audio ? .audio : .video,
                        title: entry.title,
                        author: entry.uploader.isEmpty ? playlist.author : entry.uploader,
                        thumbnail: entry.thumbnail,
                        extractor: playlist.extractorKey.isEmpty ? "Playlist" : playlist.extractorKey,
                        playlistInfo: playlist,
                        plan: itemPlan,
                        mediaType: mediaType,
                        state: .queued,
                        stage: "Waiting",
                        downloadSettings: downloadSettings,
                        privateMode: downloadSettings.privateMode,
                        subdirectoryExtractor: downloadSettings.subdirectoryExtractor,
                        playlistTitle: playlist.title,
                        playlistFolder: folder
                    )
                    tasks.append(task)
                    created.append(task)
                }
                saveTasks()
                let message = created.count == 1
                    ? "Added 1 playlist item to the download queue"
                    : "Added \(created.count) playlist items to the download queue"
                showBanner(message, style: .info)
                startNextIfNeeded()
                return created
            }
        }

        // Single video, command template, or a playlist fallback that must let
        // yt-dlp resolve its own entries by index.
        let kind: DownloadTask.Kind
        if template != nil {
            kind = .command
        } else if context.isPlaylist {
            kind = .playlist
        } else {
            kind = mediaType == .audio ? .audio : .video
        }

        var title = context.title
        var thumbnail = context.thumbnail
        if thumbnail.isEmpty, let playlist = context.playlist {
            let firstIndex = context.selectedPlaylistItems.first ?? 1
            if firstIndex >= 1, firstIndex <= playlist.entries.count {
                thumbnail = playlist.entries[firstIndex - 1].thumbnail
            } else {
                thumbnail = playlist.entries.first?.thumbnail ?? ""
            }
        }
        var extractor = context.video?.extractorLabel ?? context.playlist?.extractorKey ?? "Media"
        if extractor.isEmpty { extractor = "Media" }
        var templateText: String?
        if let template {
            title = "\(template.name) — \(context.title)"
            templateText = template.template
        }

        let task = DownloadTask(
            url: context.contextURL,
            kind: kind,
            title: title,
            author: context.author,
            thumbnail: thumbnail,
            extractor: extractor,
            sourceInfo: context.video,
            playlistInfo: context.playlist,
            plan: template == nil ? plan : nil,
            playlistItems: chosenIndices.map(String.init).joined(separator: ","),
            mediaType: mediaType,
            state: .queued,
            stage: "Waiting",
            templateName: template?.name,
            templateText: templateText,
            downloadSettings: downloadSettings,
            privateMode: downloadSettings.privateMode,
            subdirectoryExtractor: downloadSettings.subdirectoryExtractor,
            playlistTitle: context.playlist?.title
        )
        tasks.append(task)
        saveTasks()
        showBanner("Added to the download queue", style: .info)
        startNextIfNeeded()
        return [task]
    }

    /// Adds every item from a multi-link analysis to the queue using the best
    /// plan for the chosen media type and current settings.
    @discardableResult
    func enqueueBatch(
        batch: BatchAnalysis,
        mediaType: MediaType,
        settings: ImbellisSettings
    ) -> [DownloadTask] {
        var created: [DownloadTask] = []
        for item in batch.items {
            guard let plan = item.suggestedPlan(mediaType: mediaType, settings: settings) else { continue }
            let context: DownloadContext
            if let video = item.video {
                context = .video(video, url: item.url)
            } else if let playlist = item.playlist {
                let count = min(max(playlist.entries.count, 0), max(1, settings.playlistEnd))
                let indices = count > 0 ? Array(1...count) : []
                context = .playlist(playlist, url: item.url, selectedItems: indices)
            } else {
                continue
            }
            created.append(contentsOf: enqueue(
                context: context,
                plan: plan,
                mediaType: mediaType,
                template: nil,
                downloadSettings: settings
            ))
        }
        if created.count > 1 {
            showBanner("Added \(created.count) downloads to the queue", style: .info)
        }
        return created
    }

    func startNextIfNeeded() {
        // Drop any stale IDs left by a task that already finished.
        let liveIDs = Set(tasks.filter(\.isActive).map(\.id))
        activeTaskIDs.formIntersection(liveIDs)

        let limit = max(1, min(4, settingsStore.settings.clampedMaxConcurrentDownloads))
        while activeTaskIDs.count < limit {
            guard let index = tasks.firstIndex(where: { $0.state == .queued }) else { break }
            let taskID = tasks[index].id
            let resuming = tasks[index].downloadedBytes > 0
            activeTaskIDs.insert(taskID)
            tasks[index].state = .downloading
            tasks[index].stage = resuming ? "Resuming yt-dlp" : "Starting yt-dlp"
            if !resuming {
                tasks[index].progress = 0
                tasks[index].downloadedBytes = 0
                tasks[index].totalBytes = nil
                tasks[index].files = []
                tasks[index].logs = []
            }
            tasks[index].speedBytesPerSecond = nil
            tasks[index].etaSeconds = nil
            tasks[index].errorMessage = nil
            tasks[index].finishedAt = nil
            saveTasks()
            ensureBackgroundWork()
            let id = taskID
            activeWorkTasks[id] = Task { [weak self] in
                guard let self else { return }
                await self.runTask(id: id)
            }
        }
        if activeTaskIDs.isEmpty {
            endBackgroundWork()
        } else {
            updateBackgroundWork()
        }
    }

    private func outputDirectory(for task: DownloadTask) -> URL {
        switch task.kind {
        case .audio:
            return Paths.audioDirectory
        case .command:
            return Paths.commandsDirectory
        case .video, .playlist:
            return task.mediaType == .audio ? Paths.audioDirectory : Paths.videoDirectory
        }
    }

    private func runTask(id: UUID) async {
        guard let snapshot = task(id: id) else {
            finishActive(id)
            return
        }
        let settings = snapshot.downloadSettings ?? settingsStore.settings
        let outputDir = outputDirectory(for: snapshot)
        Paths.ensureDirectory(outputDir)
        let options = settings.hostOptions(
            cookiesPath: cookiesPath(for: settings),
            archivePath: Paths.archiveFile.path
        )
        var request: [String: Any] = [
            "requestId": id.uuidString,
            "taskId": id.uuidString,
            "url": snapshot.url,
            "options": options,
            "outputDir": outputDir.path,
            "mediaType": snapshot.mediaType.rawValue,
        ]
        if snapshot.kind == .command {
            request["action"] = "run_template"
            request["template"] = snapshot.templateText ?? ""
        } else {
            request["action"] = "download"
            let plan = snapshot.plan ?? FormatPlanner.autoPlan(
                mediaType: snapshot.mediaType,
                preference: settings.videoPreference,
                maxResolution: settings.maxResolution
            )
            request["plan"] = plan.hostDictionary()
            request["playlistItems"] = snapshot.playlistItems
            request["extractor"] = canonicalExtractor(for: snapshot)
            request["playlistSubdirectory"] = snapshot.kind == .playlist
                && settings.downloadPlaylist
                && settings.subdirectoryPlaylistTitle
                && !snapshot.playlistItems.isEmpty
            if let folder = snapshot.playlistFolder, !folder.isEmpty {
                request["playlistFolder"] = folder
            }
            request["subdirectoryExtractor"] = settings.subdirectoryExtractor
            request["outputTemplate"] = "%(title).200B [%(id)s].%(ext)s"
        }

        let event = await PythonClient.shared.request(request) { [weak self] hostEvent in
            guard hostEvent.type == "progress" || hostEvent.type == "status" || hostEvent.type == "log" else { return }
            Task { @MainActor [weak self] in
                self?.handleTaskEvent(hostEvent, taskID: id)
            }
        }
        handleTaskTerminal(event, taskID: id)
    }

    private func canonicalExtractor(for task: DownloadTask) -> String {
        if let key = task.sourceInfo?.extractorKey, !key.isEmpty { return key }
        if let key = task.playlistInfo?.extractorKey, !key.isEmpty { return key }
        if task.extractor != "Media" && task.extractor != "Playlist" { return task.extractor }
        return ""
    }

    private func handleTaskEvent(_ event: HostEvent, taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }), tasks[index].isActive else { return }
        if pendingStop[taskID] != nil { return }
        switch event.type {
        case "progress":
            guard tasks[index].state == .downloading else { return }
            if let path = event.filePath, !path.isEmpty {
                let relative = Paths.relativeToDocuments(URL(fileURLWithPath: path))
                var paths = tasks[index].partialPaths ?? []
                if !paths.contains(relative) {
                    paths.append(relative)
                    if paths.count > 32 { paths.removeFirst(paths.count - 32) }
                    tasks[index].partialPaths = paths
                }
            }
            let percent = max(0, min(100, event.percent ?? 0))
            tasks[index].progress = percent / 100
            if let downloaded = event.downloadedBytes { tasks[index].downloadedBytes = max(0, downloaded) }
            if let total = event.totalBytes, total > 0 { tasks[index].totalBytes = total }
            tasks[index].speedBytesPerSecond = event.speed
            tasks[index].etaSeconds = event.eta
            let phase = event.phase ?? "media"
            var stage: String
            if tasks[index].kind == .command {
                stage = "Running command"
            } else if tasks[index].mediaType == .audio {
                stage = "Downloading audio"
            } else if phase == "audio" {
                stage = "Downloading audio"
            } else if phase == "video" {
                stage = "Downloading video"
            } else {
                stage = "Downloading"
            }
            if let item = event.playlistIndex, let count = event.playlistCount, count > 0 {
                stage += " · item \(item)/\(count)"
            }
            tasks[index].stage = stage
            BackgroundExecutionCoordinator.shared.update(
                progress: tasks[index].progress,
                subtitle: "\(stage) · \(Int(percent.rounded()))%"
            )
        case "status":
            guard tasks[index].state == .downloading, let message = event.message, !message.isEmpty else { return }
            tasks[index].stage = message
            BackgroundExecutionCoordinator.shared.update(
                progress: max(tasks[index].progress, 0.01),
                subtitle: message
            )
        case "log":
            appendLog(event, to: index)
        default:
            break
        }
    }

    private func appendLog(_ event: HostEvent, to index: Int) {
        let level = (event.level ?? "info").lowercased()
        if level == "debug" && !(tasks[index].downloadSettings ?? settingsStore.settings).debugLogging { return }
        guard var message = event.message, !message.isEmpty else { return }
        if let range = message.range(of: #"^\[[a-z]+\]\s*"#, options: .regularExpression) {
            message.removeSubrange(range)
        }
        let prefix: String
        switch level {
        case "error": prefix = "✕ "
        case "warning": prefix = "! "
        default: prefix = ""
        }
        tasks[index].logs.append(prefix + String(message.prefix(500)))
        if tasks[index].logs.count > 80 {
            tasks[index].logs.removeFirst(tasks[index].logs.count - 80)
        }
    }

    private func handleTaskTerminal(_ event: HostEvent, taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
            finishActive(taskID)
            return
        }
        switch event.type {
        case "paused":
            finishPaused(taskID, files: event.files)
        case "cancelled":
            finishCanceled(taskID)
        case "error":
            let message = event.message ?? "The download failed."
            if pendingStop[taskID] == .pause {
                finishPaused(taskID, files: event.files)
                return
            }
            let wasCanceled = tasks[index].state == .canceled
                || pendingStop[taskID] == .cancel
                || message.lowercased().contains("cancel")
            if wasCanceled {
                finishCanceled(taskID)
            } else {
                if let detail = event.detail, !detail.isEmpty {
                    let lines = detail.split(whereSeparator: \.isNewline).suffix(12)
                    tasks[index].logs.append(contentsOf: lines.map { String($0.prefix(500)) })
                }
                tasks[index].state = .failed
                tasks[index].stage = "Failed"
                tasks[index].errorMessage = message
                tasks[index].speedBytesPerSecond = nil
                tasks[index].etaSeconds = nil
                tasks[index].finishedAt = Date()
                tasks[index].progress = 0
                pendingStop.removeValue(forKey: taskID)
                saveTasks()
                showBanner(message, style: .error)
                finishActive(taskID)
            }
        case "done":
            let task = Task { [weak self] in
                guard let self else { return }
                await self.completeTask(event, taskID: taskID)
            }
            mergeTasks[taskID] = task
        default:
            tasks[index].state = .failed
            tasks[index].stage = "Failed"
            tasks[index].errorMessage = "The download engine stopped unexpectedly."
            tasks[index].finishedAt = Date()
            pendingStop.removeValue(forKey: taskID)
            saveTasks()
            showBanner("The download engine stopped unexpectedly.", style: .error)
            finishActive(taskID)
        }
    }

    private func completeTask(_ event: HostEvent, taskID: UUID) async {
        guard let initial = task(id: taskID) else {
            finishActive(taskID)
            return
        }
        let groups = event.groups ?? []
        let fm = FileManager.default
        var finalPaths: [URL] = []
        var position = 0
        let total = max(groups.count, 1)

        for group in groups {
            position += 1
            if pendingStop[taskID] == .cancel {
                finishCanceled(taskID)
                return
            }
            if let videoPath = group.video, let audioPath = group.audio {
                guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
                    finishActive(taskID)
                    return
                }
                tasks[index].state = .merging
                tasks[index].stage = total > 1
                    ? "Merging \(position) of \(total)"
                    : "Merging video and audio"
                tasks[index].progress = 0.98
                tasks[index].speedBytesPerSecond = nil
                tasks[index].etaSeconds = nil
                let baseURL = URL(fileURLWithPath: group.base)
                let sidecars = (group.sidecars ?? []).map { URL(fileURLWithPath: $0) }
                do {
                    let result = try await AVMerger.merge(
                        videoURL: URL(fileURLWithPath: videoPath),
                        audioURL: URL(fileURLWithPath: audioPath),
                        base: baseURL,
                        sidecars: sidecars
                    )
                    try? fm.removeItem(atPath: videoPath)
                    try? fm.removeItem(atPath: audioPath)
                    finalPaths.append(result.outputURL)
                } catch {
                    try? fm.removeItem(atPath: videoPath)
                    try? fm.removeItem(atPath: audioPath)
                    for sidecar in sidecars {
                        try? fm.removeItem(at: sidecar)
                    }
                    if pendingStop[taskID] == .cancel || error is CancellationError {
                        finishCanceled(taskID)
                    } else {
                        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                        failTask(taskID, message: message)
                    }
                    return
                }
            } else {
                for path in group.files {
                    let url = URL(fileURLWithPath: path)
                    if fm.fileExists(atPath: path) && !finalPaths.contains(url) {
                        finalPaths.append(url)
                    }
                }
            }
        }

        if pendingStop[taskID] == .cancel {
            for url in finalPaths { try? fm.removeItem(at: url) }
            finishCanceled(taskID)
            return
        }

        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
            for url in finalPaths { try? fm.removeItem(at: url) }
            finishActive(taskID)
            return
        }

        var downloadedFiles: [DownloadedFile] = []
        for url in finalPaths {
            let size = Paths.fileSize(url)
            downloadedFiles.append(DownloadedFile(
                relativePath: Paths.relativeToDocuments(url),
                byteSize: size
            ))
        }

        if downloadedFiles.isEmpty && initial.kind != .command {
            failTask(taskID, message: "The download finished without producing a file.")
            return
        }

        let finishedAt = Date()
        tasks[index].files = downloadedFiles
        tasks[index].state = .completed
        tasks[index].stage = downloadedFiles.isEmpty ? "Command completed" : "Completed"
        tasks[index].progress = 1
        tasks[index].downloadedBytes = downloadedFiles.reduce(0) { $0 + $1.byteSize }
        tasks[index].totalBytes = tasks[index].downloadedBytes > 0 ? tasks[index].downloadedBytes : nil
        tasks[index].speedBytesPerSecond = nil
        tasks[index].etaSeconds = nil
        tasks[index].errorMessage = nil
        tasks[index].finishedAt = finishedAt
        tasks[index].partialPaths = nil
        pendingStop.removeValue(forKey: taskID)

        if !initial.privateMode && !downloadedFiles.isEmpty {
            addLibraryEntries(task: initial, files: downloadedFiles, finishedAt: finishedAt)
        }
        saveTasks()

        if downloadedFiles.isEmpty {
            showBanner("Command completed", style: .success)
        } else if downloadedFiles.count == 1 {
            showBanner("Download complete", style: .success)
        } else {
            showBanner("Downloaded \(downloadedFiles.count) files", style: .success)
        }
        backgroundSucceeded = true
        finishActive(taskID)
    }

    private func failTask(_ taskID: UUID, message: String) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
            finishActive(taskID)
            return
        }
        tasks[index].state = .failed
        tasks[index].stage = "Failed"
        tasks[index].errorMessage = message
        tasks[index].speedBytesPerSecond = nil
        tasks[index].etaSeconds = nil
        tasks[index].finishedAt = Date()
        tasks[index].progress = 0
        pendingStop.removeValue(forKey: taskID)
        saveTasks()
        showBanner(message, style: .error)
        finishActive(taskID)
    }

    private func finishPaused(_ taskID: UUID, files: [String]? = nil) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
            finishActive(taskID)
            return
        }
        if let files {
            var paths = tasks[index].partialPaths ?? []
            for path in files where !path.isEmpty {
                let relative = Paths.relativeToDocuments(URL(fileURLWithPath: path))
                if !paths.contains(relative) { paths.append(relative) }
            }
            tasks[index].partialPaths = Array(paths.suffix(32))
        }
        tasks[index].state = .paused
        tasks[index].stage = "Paused"
        tasks[index].speedBytesPerSecond = nil
        tasks[index].etaSeconds = nil
        tasks[index].errorMessage = nil
        tasks[index].finishedAt = nil
        pendingStop.removeValue(forKey: taskID)
        saveTasks()
        showBanner("Download paused", style: .info)
        finishActive(taskID)
    }

    private func finishCanceled(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else {
            finishActive(taskID)
            return
        }
        cleanupTaskPartials(for: tasks[index])
        tasks[index].state = .canceled
        tasks[index].stage = "Canceled"
        tasks[index].speedBytesPerSecond = nil
        tasks[index].etaSeconds = nil
        tasks[index].errorMessage = nil
        tasks[index].finishedAt = Date()
        tasks[index].progress = 0
        tasks[index].downloadedBytes = 0
        tasks[index].totalBytes = nil
        tasks[index].partialPaths = nil
        pendingStop.removeValue(forKey: taskID)
        saveTasks()
        showBanner("Download canceled", style: .info)
        finishActive(taskID)
    }

    /// Deletes only the partial/output files recorded for one task, so cancelling
    /// never touches another concurrent download in the same folder.
    private func cleanupTaskPartials(for task: DownloadTask) {
        let fm = FileManager.default
        for relative in task.partialPaths ?? [] {
            let url = Paths.absoluteURL(forDocumentRelative: relative)
            let folder = url.deletingLastPathComponent()
            let base = url.lastPathComponent
            guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else {
                try? fm.removeItem(at: url)
                continue
            }
            for name in names {
                let matches = name == base
                    || name.hasPrefix(base + ".part")
                    || name.hasPrefix(base + "-Frag")
                    || name.hasPrefix(base + ".ytdl")
                    || name.hasPrefix(base + ".temp")
                    || name.hasPrefix(base + ".tmp")
                if matches {
                    try? fm.removeItem(at: folder.appendingPathComponent(name))
                }
            }
        }
    }

    private func finishActive(_ taskID: UUID) {
        activeTaskIDs.remove(taskID)
        activeWorkTasks.removeValue(forKey: taskID)
        mergeTasks.removeValue(forKey: taskID)
        if removeAfterCancel.remove(taskID) != nil {
            tasks.removeAll { $0.id == taskID }
            saveTasks()
        }
        if activeTaskIDs.isEmpty {
            endBackgroundWork()
        } else {
            updateBackgroundWork()
        }
        startNextIfNeeded()
    }

    // MARK: Task controls

    /// Pauses a running download while keeping its `.part` files for Resume.
    func pauseTask(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        switch tasks[index].state {
        case .queued:
            tasks[index].state = .paused
            tasks[index].stage = "Paused"
            tasks[index].finishedAt = nil
            saveTasks()
            showBanner("Download paused", style: .info)
        case .downloading:
            guard pendingStop[taskID] == nil else { return }
            pendingStop[taskID] = .pause
            tasks[index].stage = "Pausing…"
            saveTasks()
            PythonClient.shared.cancel(requestID: taskID.uuidString, mode: .pause)
            showBanner("Pausing download…", style: .info)
        case .merging:
            showBanner("Wait for merging to finish before pausing.", style: .info)
        default:
            break
        }
    }

    /// Re-queues a paused task. yt-dlp continues existing `.part` files.
    func resumeTask(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }),
              tasks[index].state == .paused else { return }
        tasks[index].state = .queued
        tasks[index].stage = "Waiting"
        tasks[index].errorMessage = nil
        tasks[index].finishedAt = nil
        saveTasks()
        startNextIfNeeded()
    }

    func cancelTask(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        switch tasks[index].state {
        case .queued:
            tasks[index].state = .canceled
            tasks[index].stage = "Canceled"
            tasks[index].finishedAt = Date()
            if removeAfterCancel.remove(taskID) != nil {
                tasks.remove(at: index)
            }
            saveTasks()
            showBanner("Removed from the queue", style: .info)
            startNextIfNeeded()
        case .paused:
            cleanupTaskPartials(for: tasks[index])
            tasks[index].state = .canceled
            tasks[index].stage = "Canceled"
            tasks[index].speedBytesPerSecond = nil
            tasks[index].etaSeconds = nil
            tasks[index].errorMessage = nil
            tasks[index].finishedAt = Date()
            tasks[index].progress = 0
            tasks[index].downloadedBytes = 0
            tasks[index].totalBytes = nil
            tasks[index].partialPaths = nil
            pendingStop.removeValue(forKey: taskID)
            saveTasks()
            showBanner("Download canceled", style: .info)
            finishActive(taskID)
        case .downloading:
            guard pendingStop[taskID] == nil else { return }
            pendingStop[taskID] = .cancel
            tasks[index].stage = "Canceling…"
            saveTasks()
            showBanner("Stopping the download…", style: .info)
            PythonClient.shared.cancel(requestID: taskID.uuidString, mode: .cancel)
        case .merging:
            guard pendingStop[taskID] == nil else { return }
            pendingStop[taskID] = .cancel
            tasks[index].stage = "Canceling…"
            saveTasks()
            mergeTasks[taskID]?.cancel()
            showBanner("Stopping the download…", style: .info)
        default:
            break
        }
    }

    func removeTask(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        switch tasks[index].state {
        case .queued, .downloading, .merging, .paused:
            removeAfterCancel.insert(taskID)
            cancelTask(taskID)
        default:
            tasks.remove(at: index)
            saveTasks()
        }
    }

    func retryTask(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }),
              tasks[index].state == .failed || tasks[index].state == .canceled else { return }
        tasks[index].state = .queued
        tasks[index].stage = "Waiting"
        tasks[index].progress = 0
        tasks[index].downloadedBytes = 0
        tasks[index].totalBytes = nil
        tasks[index].speedBytesPerSecond = nil
        tasks[index].etaSeconds = nil
        tasks[index].errorMessage = nil
        tasks[index].files = []
        tasks[index].logs = []
        tasks[index].finishedAt = nil
        pendingStop.removeValue(forKey: taskID)
        saveTasks()
        startNextIfNeeded()
    }

    /// Pauses every running task.
    func pauseAllActive() {
        for id in activeTaskIDsSnapshot() where task(id: id)?.state == .downloading {
            pauseTask(id)
        }
    }

    /// Re-queues every paused task.
    func resumeAllPaused() {
        var resumed = 0
        for index in tasks.indices where tasks[index].state == .paused {
            tasks[index].state = .queued
            tasks[index].stage = "Waiting"
            tasks[index].errorMessage = nil
            tasks[index].finishedAt = nil
            resumed += 1
        }
        guard resumed > 0 else { return }
        saveTasks()
        showBanner(resumed == 1 ? "Resuming 1 download" : "Resuming \(resumed) downloads", style: .info)
        startNextIfNeeded()
    }

    /// Re-queues every failed or canceled task.
    func retryAllFailed() {
        var count = 0
        for index in tasks.indices where tasks[index].state == .failed || tasks[index].state == .canceled {
            tasks[index].state = .queued
            tasks[index].stage = "Waiting"
            tasks[index].progress = 0
            tasks[index].downloadedBytes = 0
            tasks[index].totalBytes = nil
            tasks[index].speedBytesPerSecond = nil
            tasks[index].etaSeconds = nil
            tasks[index].errorMessage = nil
            tasks[index].files = []
            tasks[index].logs = []
            tasks[index].finishedAt = nil
            pendingStop.removeValue(forKey: tasks[index].id)
            count += 1
        }
        guard count > 0 else { return }
        saveTasks()
        showBanner(count == 1 ? "Retrying 1 download" : "Retrying \(count) downloads", style: .info)
        startNextIfNeeded()
    }

    /// Cancels every currently running task.
    func cancelAllActive() {
        for id in activeTaskIDsSnapshot() {
            cancelTask(id)
        }
    }

    private func activeTaskIDsSnapshot() -> [UUID] {
        Array(activeTaskIDs)
    }

    func clearFinishedTasks() {
        for task in tasks where task.isTerminal {
            cleanupTaskPartials(for: task)
        }
        tasks.removeAll { $0.isTerminal }
        saveTasks()
    }

    /// Cancels every task that is still waiting. The active task (if any) is not
    /// touched and will continue when it starts its own completion handler.
    func cancelQueuedTasks() {
        var canceledCount = 0
        var removedIDs = Set<UUID>()
        for index in tasks.indices where tasks[index].state == .queued {
            tasks[index].state = .canceled
            tasks[index].stage = "Canceled"
            tasks[index].finishedAt = Date()
            canceledCount += 1
            if removeAfterCancel.contains(tasks[index].id) {
                removedIDs.insert(tasks[index].id)
            }
        }
        if !removedIDs.isEmpty {
            tasks.removeAll { removedIDs.contains($0.id) }
            removeAfterCancel.subtract(removedIDs)
        }
        guard canceledCount > 0 else { return }
        saveTasks()
        showBanner(canceledCount == 1 ? "Canceled 1 queued item" : "Canceled \(canceledCount) queued items", style: .info)
    }

    // MARK: Background execution

    private func ensureBackgroundWork() {
        if backgroundTaskID == .invalid {
            backgroundSucceeded = false
            backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "Imbellis downloads") { [weak self] in
                Task { @MainActor [weak self] in
                    self?.backgroundTimeExpired()
                }
            }
            UIApplication.shared.isIdleTimerDisabled = true
            BackgroundExecutionCoordinator.shared.start(
                title: "Imbellis is downloading",
                subtitle: "Preparing downloads",
                onExpire: { [weak self] in
                    self?.backgroundContinuedExpired()
                }
            )
        }
        updateBackgroundWork()
    }

    private func updateBackgroundWork() {
        guard !activeTaskIDs.isEmpty else { return }
        let active = tasks.filter(\.isActive)
        guard !active.isEmpty else { return }
        let progress = active.reduce(0.0) { $0 + max(0, min(1, $1.progress)) } / Double(active.count)
        let count = active.count
        let text = count == 1
            ? "\(active[0].stage) · \(Int((progress * 100).rounded()))%"
            : "\(count) active · \(Int((progress * 100).rounded()))%"
        BackgroundExecutionCoordinator.shared.update(progress: progress, subtitle: text)
    }

    private func endBackgroundWork() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
        UIApplication.shared.isIdleTimerDisabled = false
        BackgroundExecutionCoordinator.shared.finish(success: backgroundSucceeded)
        backgroundSucceeded = false
    }

    /// Legacy `beginBackgroundTask` window expired. If iOS 26's continuous
    /// background task is active (or about to be adopted), keep running.
    private func backgroundTimeExpired() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
        if BackgroundExecutionCoordinator.shared.hasSystemContinuation {
            return
        }
        guard hasActiveDownload else { return }
        showBanner("Background time limit reached. Canceling active downloads.", style: .info)
        for id in activeTaskIDsSnapshot() {
            cancelTask(id)
        }
    }

    /// The continued-processing task was ended by the system or user.
    private func backgroundContinuedExpired() {
        guard hasActiveDownload else { return }
        showBanner("iOS ended the background task. Canceling active downloads.", style: .info)
        for id in activeTaskIDsSnapshot() {
            cancelTask(id)
        }
    }

    // MARK: Persistence helpers

    func saveTasks() {
        JSONFile.save(tasks, to: Paths.tasksFile)
    }

    func saveLibrary() {
        JSONFile.save(library, to: Paths.libraryFile)
    }

    func saveTemplates() {
        JSONFile.save(templates, to: Paths.templatesFile)
    }

    func saveCookieProfiles() {
        JSONFile.save(cookieProfiles, to: Paths.cookiesIndexFile)
    }

    // MARK: Library

    private func addLibraryEntries(task: DownloadTask, files: [DownloadedFile], finishedAt: Date) {
        var newEntries: [LibraryEntry] = []
        let singleSourceTitle = files.count == 1 && task.kind != .playlist && task.kind != .command
        for file in files {
            let url = Paths.absoluteURL(forDocumentRelative: file.relativePath)
            let stem = url.deletingPathExtension().lastPathComponent
            let title: String
            if singleSourceTitle && !task.title.isEmpty {
                title = task.title
            } else {
                title = Self.strippingTrailingBracketID(stem)
            }
            let entry = LibraryEntry(
                title: title.isEmpty ? file.fileName : title,
                author: task.author,
                sourceURL: task.url,
                thumbnail: task.thumbnail,
                relativePath: file.relativePath,
                extractor: task.extractor,
                mediaType: libraryMediaType(for: url, task: task),
                byteSize: file.byteSize,
                duration: singleSourceTitle ? task.sourceInfo?.duration : nil,
                createdAt: finishedAt
            )
            newEntries.append(entry)
        }
        library.insert(contentsOf: newEntries, at: 0)
        saveLibrary()
    }

    /// Template commands can produce any media type, so classify those files by
    /// extension. Standard downloads know their media type up front.
    private func libraryMediaType(for url: URL, task: DownloadTask) -> MediaType {
        guard task.kind == .command else { return task.mediaType }
        let audioExtensions: Set<String> = ["m4a", "mp3", "aac", "opus", "ogg", "flac", "wav", "weba"]
        return audioExtensions.contains(url.pathExtension.lowercased()) ? .audio : .video
    }

    private static func strippingTrailingBracketID(_ stem: String) -> String {
        let pattern = #"\s*\[[^\[\]]+\]\s*$"#
        if let range = stem.range(of: pattern, options: .regularExpression) {
            return String(stem[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return stem
    }

    func deleteLibraryEntry(_ entry: LibraryEntry, deleteFile: Bool) {
        if deleteFile {
            let url = Paths.absoluteURL(forDocumentRelative: entry.relativePath)
            try? FileManager.default.removeItem(at: url)
            deleteMatchingSidecars(for: url)
        }
        library.removeAll { $0.id == entry.id }
        saveLibrary()
    }

    func clearLibrary(deleteFiles: Bool) {
        if deleteFiles {
            for entry in library {
                let url = Paths.absoluteURL(forDocumentRelative: entry.relativePath)
                try? FileManager.default.removeItem(at: url)
                deleteMatchingSidecars(for: url)
            }
        }
        library.removeAll()
        saveLibrary()
    }

    private func deleteMatchingSidecars(for url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let prefix = stem + "."
        if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: item)
            }
        }
    }

    /// Deletes a downloaded file (and its sidecars), removes any matching saved
    /// media entry, and clears the file from download history.
    func deleteDownloadedFile(relativePath: String) {
        let url = Paths.absoluteURL(forDocumentRelative: relativePath)
        try? FileManager.default.removeItem(at: url)
        deleteMatchingSidecars(for: url)
        library.removeAll { $0.relativePath == relativePath }
        for index in tasks.indices {
            tasks[index].files.removeAll { $0.relativePath == relativePath }
        }
        tasks.removeAll { $0.state == .completed && $0.files.isEmpty }
        saveLibrary()
        saveTasks()
    }

    /// Deletes every downloaded file tracked by saved media or download history.
    func deleteAllDownloadedFiles() {
        var paths = Set(library.map(\.relativePath))
        for task in tasks {
            for file in task.files { paths.insert(file.relativePath) }
        }
        let fm = FileManager.default
        for path in paths {
            let url = Paths.absoluteURL(forDocumentRelative: path)
            try? fm.removeItem(at: url)
            deleteMatchingSidecars(for: url)
        }
        library.removeAll()
        for index in tasks.indices {
            tasks[index].files.removeAll()
        }
        tasks.removeAll { $0.state == .completed && $0.files.isEmpty }
        saveLibrary()
        saveTasks()
    }

    func fileURL(for entry: LibraryEntry) -> URL {
        Paths.absoluteURL(forDocumentRelative: entry.relativePath)
    }

    func fileExists(for entry: LibraryEntry) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: entry).path)
    }

    // MARK: Templates

    func saveTemplate(_ template: CommandTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        saveTemplates()
    }

    func deleteTemplate(_ template: CommandTemplate) {
        templates.removeAll { $0.id == template.id }
        saveTemplates()
    }

    func resetTemplates() {
        templates = CommandTemplate.starterTemplates
        saveTemplates()
    }

    // MARK: Cookies

    func activeCookiesPath() -> String? {
        let current = settingsStore.settings
        return cookiesPath(for: current)
    }

    func cookiesPath(for settings: ImbellisSettings) -> String? {
        guard settings.cookiesEnabled,
              let id = settings.cookieProfileID,
              let profile = cookieProfiles.first(where: { $0.id == id }) else { return nil }
        let url = Paths.cookieFileURL(named: profile.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url.path : nil
    }

    func cookieFileExists(for profile: CookieProfile) -> Bool {
        FileManager.default.fileExists(atPath: Paths.cookieFileURL(named: profile.fileName).path)
    }

    @discardableResult
    func createCookieProfile(name: String, loginURL: String) -> CookieProfile {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = CookieProfile(
            name: trimmedName.isEmpty ? "Cookie profile" : trimmedName,
            loginURL: loginURL.trimmingCharacters(in: .whitespacesAndNewlines),
            fileName: "cookies-\(UUID().uuidString.lowercased()).txt"
        )
        cookieProfiles.append(profile)
        saveCookieProfiles()
        return profile
    }

    func saveCapturedCookies(profileID: UUID, content: String) {
        guard NetscapeCookies.looksValid(content),
              let index = cookieProfiles.firstIndex(where: { $0.id == profileID }) else {
            showBanner("No usable cookies were captured. Sign in first, then try again.", style: .error)
            return
        }
        let url = Paths.cookieFileURL(named: cookieProfiles[index].fileName)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            showBanner("Could not save the cookie file: \(error.localizedDescription)", style: .error)
            return
        }
        cookieProfiles[index].updatedAt = Date()
        saveCookieProfiles()
        settingsStore.settings.cookieProfileID = profileID
        settingsStore.settings.cookiesEnabled = true
        showBanner("Cookies saved for \(cookieProfiles[index].name)", style: .success)
    }

    @discardableResult
    func importCookieProfile(name: String, content: String) -> Bool {
        guard NetscapeCookies.looksValid(content) else {
            showBanner("That file is not a Netscape cookies.txt file (tab-separated columns were not found).", style: .error)
            return false
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = CookieProfile(
            name: trimmedName.isEmpty ? "Imported cookies" : trimmedName,
            loginURL: "",
            fileName: "cookies-\(UUID().uuidString.lowercased()).txt"
        )
        let url = Paths.cookieFileURL(named: profile.fileName)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            showBanner("Could not save the cookie file: \(error.localizedDescription)", style: .error)
            return false
        }
        cookieProfiles.append(profile)
        saveCookieProfiles()
        settingsStore.settings.cookieProfileID = profile.id
        settingsStore.settings.cookiesEnabled = true
        showBanner("Imported \(profile.name)", style: .success)
        return true
    }

    func renameCookieProfile(_ profileID: UUID, to newName: String) {
        guard let index = cookieProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        cookieProfiles[index].name = trimmed
        saveCookieProfiles()
    }

    func selectCookieProfile(_ profileID: UUID) {
        settingsStore.settings.cookieProfileID = profileID
        settingsStore.settings.cookiesEnabled = true
    }

    func deleteCookieProfile(_ profileID: UUID) {
        guard let index = cookieProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        let profile = cookieProfiles.remove(at: index)
        try? FileManager.default.removeItem(at: Paths.cookieFileURL(named: profile.fileName))
        saveCookieProfiles()
        if settingsStore.settings.cookieProfileID == profileID {
            settingsStore.settings.cookieProfileID = nil
            settingsStore.settings.cookiesEnabled = false
        }
    }
}
