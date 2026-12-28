import Foundation
import Observation
import CryptoKit
import ImbellisCore

enum UpdatePhase: Equatable {
    case idle
    case checking
    case downloading
    case verifying
    case installing
    case upToDate(String)
    case updated(String)
    case failed(String)

    var isWorking: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing: return true
        default: return false
        }
    }

    var statusText: String {
        switch self {
        case .idle: return ""
        case .checking: return "Checking for updates…"
        case .downloading: return "Downloading yt-dlp…"
        case .verifying: return "Verifying checksum…"
        case .installing: return "Installing yt-dlp…"
        case .upToDate(let version): return "yt-dlp \(version) is up to date."
        case .updated(let version): return "yt-dlp \(version) installed and active."
        case .failed(let message): return message
        }
    }
}

enum UpdateError: LocalizedError {
    case badResponse(Int)
    case missingAsset
    case checksumMissing
    case checksumMismatch
    case invalidArchive(String)
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .badResponse(let status):
            if status == 403 { return "GitHub refused the update check (rate limit). Try again later." }
            if status == 404 { return "No yt-dlp release was found for this channel." }
            return "The update server returned HTTP \(status)."
        case .missingAsset: return "The yt-dlp release is missing its archive or checksum asset."
        case .checksumMissing: return "The release checksum file did not contain a hash for yt-dlp."
        case .checksumMismatch: return "Checksum verification failed. The downloaded yt-dlp was discarded."
        case .invalidArchive(let reason): return "The downloaded yt-dlp archive is not usable: \(reason)"
        case .notConfigured: return "The updater is not configured."
        }
    }
}

/// Implements Imbellis's built-in yt-dlp updater on iOS: picks the stable or nightly
/// release channel, checks GitHub, downloads the official zipapp, verifies its
/// SHA-256 against SHA2-256SUMS, and atomically installs it for the next run.
@MainActor
@Observable
final class YtdlpManager {
    var activeVersion: String = ""
    var bundledVersion: String = ""
    var remoteVersion: String = ""
    var pythonVersion: String = ""
    var sslVersion: String = ""
    var ffmpegVersion: String = ""
    var jsRuntime: String = ""
    var phase: UpdatePhase = .idle
    var loadedInInterpreter: Bool = false
    var lastUpdateDate: Date?
    var installedChannel: String = ""
    var hasUserArchive: Bool = false

    private static let lastCheckKey = "imbellis.ytdlp.lastCheck"
    private var autoUpdateChecked = false
    private var lastCheckDate: Date?

    init() {
        if let metadata = JSONFile.load(UpdateMetadata.self, from: Paths.updateMetadataFile),
           FileManager.default.fileExists(atPath: Paths.userYtdlpArchive.path) {
            lastUpdateDate = metadata.installedAt
            installedChannel = metadata.channel
            hasUserArchive = true
        }
        lastCheckDate = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    var isWorking: Bool { phase.isWorking }

    var displayVersion: String {
        activeVersion.isEmpty ? "Unknown" : activeVersion
    }

    var updateChannelLabel: String {
        if hasUserArchive {
            return YtdlpChannel(rawValue: installedChannel)?.displayName ?? installedChannel.capitalized
        }
        return "Bundled"
    }

    var lastUpdateText: String {
        guard let lastUpdateDate else { return "Never updated in this install" }
        return DisplayFormat.dateTime(lastUpdateDate)
    }

    /// Reads the active archive's version (and the bundled fallback) without
    /// importing yt_dlp, so the updater can run before any download.
    func refreshInstalled() async {
        let active = await PythonClient.shared.request([
            "action": "version",
            "ytdlpPath": Paths.activeYtdlpArchive.path,
        ])
        if active.type == "result" {
            activeVersion = active.version ?? ""
            pythonVersion = active.pythonVersion ?? ""
            sslVersion = active.sslVersion ?? active.sslError ?? ""
            ffmpegVersion = active.ffmpegVersion ?? ""
            jsRuntime = active.jsRuntime ?? ""
            loadedInInterpreter = active.ytdlpLoaded ?? false
            hasUserArchive = FileManager.default.fileExists(atPath: Paths.userYtdlpArchive.path)
            if hasUserArchive, let metadata = JSONFile.load(UpdateMetadata.self, from: Paths.updateMetadataFile) {
                lastUpdateDate = metadata.installedAt
                installedChannel = metadata.channel
            }
        } else {
            phase = .failed(active.message ?? "Could not read the yt-dlp version.")
        }

        let bundled = await PythonClient.shared.request([
            "action": "version",
            "ytdlpPath": Paths.bundledYtdlpArchive.path,
        ])
        if bundled.type == "result" {
            bundledVersion = bundled.version ?? ""
            if bundledVersion.isEmpty { bundledVersion = YtdlpVersion(activeVersion).isValid ? activeVersion : "" }
        } else {
            bundledVersion = activeVersion
        }
    }

    /// Called once at launch. Mirrors Imbellis's YtdlpUpdater: run when auto-update is
    /// on (or no version is known) and the configured interval has elapsed.
    func autoUpdateIfNeeded(settings: ImbellisSettings) async {
        guard !autoUpdateChecked else { return }
        autoUpdateChecked = true
        guard settings.ytdlpAutoUpdate || activeVersion.isEmpty else { return }
        // The interval is measured from the last successful channel check, not
        // only from the last install: "already up to date" counts as a check.
        let reference = lastCheckDate ?? lastUpdateDate
        let due: Bool
        if let reference {
            due = Date().timeIntervalSince(reference) >= settings.ytdlpUpdateInterval.seconds
        } else {
            due = true
        }
        guard due else { return }
        await update(force: false, channel: settings.ytdlpChannel, automatic: true)
    }

    /// Manually or automatically checks the channel and installs a newer archive.
    func update(force: Bool, channel: YtdlpChannel, automatic: Bool = false) async {
        guard !phase.isWorking else { return }
        phase = .checking
        remoteVersion = ""
        do {
            let release = try await fetchRelease(channel: channel)
            // Record a completed channel check so auto-update waits for the
            // configured interval even when no newer archive exists.
            lastCheckDate = Date()
            UserDefaults.standard.set(lastCheckDate, forKey: Self.lastCheckKey)
            remoteVersion = release.tagName

            let current = YtdlpVersion(activeVersion)
            let remote = release.version
            // Switching channels (for example Nightly -> Stable) installs that
            // channel's latest archive even when it is numerically older.
            let channelChanged = hasUserArchive && installedChannel != channel.rawValue
            let shouldInstall = force || channelChanged || !current.isValid || !remote.isValid || current < remote
            if !shouldInstall {
                phase = .upToDate(activeVersion)
                return
            }

            guard let archiveURL = release.archiveURL, let sumsURL = release.checksumsURL else {
                throw UpdateError.missingAsset
            }

            phase = .downloading
            let (temporaryURL, response) = try await URLSession.shared.download(from: archiveURL)
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            try validate(response: response)

            phase = .verifying
            let archiveData = try Data(contentsOf: temporaryURL)
            guard archiveData.count > 100_000 else {
                throw UpdateError.invalidArchive("the download was unexpectedly small")
            }
            let digest = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()

            let (sumsData, sumsResponse) = try await URLSession.shared.data(from: sumsURL)
            try validate(response: sumsResponse)
            let sumsText = String(decoding: sumsData, as: UTF8.self)
            guard let expected = YtdlpRelease.expectedSHA256(from: sumsText) else {
                throw UpdateError.checksumMissing
            }
            guard digest == expected else {
                throw UpdateError.checksumMismatch
            }

            // Ask the embedded interpreter to inspect the zipapp's version.py
            // before replacing the working copy.
            let inspected = await PythonClient.shared.request([
                "action": "version",
                "ytdlpPath": temporaryURL.path,
            ])
            guard inspected.type == "result" else {
                throw UpdateError.invalidArchive(inspected.message ?? "unreadable archive")
            }
            // The interpreter reports whether yt_dlp is already in sys.modules.
            // The Python host detects the changed archive on the next request,
            // purges the old yt_dlp modules and imports the new archive, so an
            // update applies immediately without reopening the app.
            if let loaded = inspected.ytdlpLoaded {
                loadedInInterpreter = loaded
            }
            let archiveVersion = inspected.version ?? ""
            let inspectedVersion = YtdlpVersion(archiveVersion)
            if remote.isValid, inspectedVersion.isValid, inspectedVersion < remote {
                throw UpdateError.invalidArchive("it reports \(archiveVersion), expected \(release.tagName)")
            }
            if archiveVersion.isEmpty {
                throw UpdateError.invalidArchive("it has no version file")
            }

            phase = .installing
            Paths.ensureDirectory(Paths.ytdlpDirectory)
            let staging = Paths.ytdlpDirectory.appendingPathComponent("yt-dlp.new")
            let fm = FileManager.default
            try? fm.removeItem(at: staging)
            try archiveData.write(to: staging, options: .atomic)
            if fm.fileExists(atPath: Paths.userYtdlpArchive.path) {
                _ = try fm.replaceItemAt(Paths.userYtdlpArchive, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: Paths.userYtdlpArchive)
            }

            let now = Date()
            let metadata = UpdateMetadata(
                version: archiveVersion,
                channel: channel.rawValue,
                installedAt: now,
                sourceTag: release.tagName
            )
            JSONFile.save(metadata, to: Paths.updateMetadataFile)
            activeVersion = archiveVersion
            lastUpdateDate = now
            installedChannel = channel.rawValue
            hasUserArchive = true
            // imbellis_host detects the changed archive stamp on the next request and
            // hot-reloads yt_dlp, including yt_dlp_ejs and the EJS/FFmpeg shims.
            phase = .updated(archiveVersion)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            phase = .failed(friendlyNetworkError(error, fallback: message))
        }
    }

    private func fetchRelease(channel: YtdlpChannel) async throws -> YtdlpRelease {
        var request = URLRequest(url: channel.releaseAPIURL)
        request.timeoutInterval = 30
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Imbellis-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response: response)
        do {
            return try JSONDecoder().decode(YtdlpRelease.self, from: data)
        } catch {
            throw UpdateError.invalidArchive("GitHub's response could not be read")
        }
    }

    private func validate(response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw UpdateError.badResponse(-1) }
        guard (200..<300).contains(http.statusCode) else { throw UpdateError.badResponse(http.statusCode) }
    }

    private func friendlyNetworkError(_ error: Error, fallback: String) -> String {
        if let updateError = error as? UpdateError {
            return updateError.errorDescription ?? fallback
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet: return "No internet connection. yt-dlp was not updated."
            case NSURLErrorTimedOut: return "The update check timed out. Try again."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost: return "Could not reach GitHub. Check your connection and try again."
            default: break
            }
        }
        return fallback
    }
}
