import Foundation
import Observation
import ImbellisCore

enum AppUpdatePhase: Equatable {
    case idle
    case checking
    case upToDate(String)
    case updateAvailable(String)
    case failed(String)

    var isWorking: Bool {
        if case .checking = self { return true }
        return false
    }

    var statusText: String {
        switch self {
        case .idle: return ""
        case .checking: return "Checking for app update…"
        case .upToDate(let version): return "Imbellis \(version) is up to date."
        case .updateAvailable(let version): return "Imbellis \(version) is available."
        case .failed(let message): return message
        }
    }
}

enum AppUpdateError: LocalizedError {
    case badResponse(Int)
    case noRelease
    case decoding

    var errorDescription: String? {
        switch self {
        case .badResponse(let status):
            if status == 403 { return "GitHub refused the update check (rate limit). Try again later." }
            return "GitHub returned HTTP \(status)."
        case .noRelease:
            return "No app release was found on GitHub."
        case .decoding:
            return "The app release could not be read."
        }
    }
}

/// Checks the latest Imbellis release on GitHub. App updates are installed by
/// opening the release page; the app itself cannot self-install on iOS.
@MainActor
@Observable
final class AppUpdateManager {
    var phase: AppUpdatePhase = .idle
    var latestVersion: String = ""
    var releaseNotes: String = ""
    var releasePageURL: URL?
    var lastChecked: Date?
    var showUpdatePopup = false

    private static let releaseAPIURL = URL(string: "https://api.github.com/repos/dan1165/imbellis/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/dan1165/imbellis/releases/latest")!
    private static let dismissedKey = "imbellis.appUpdate.dismissedVersion"

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    var isWorking: Bool { phase.isWorking }

    func dismissUpdatePopup() {
        showUpdatePopup = false
        if !latestVersion.isEmpty {
            UserDefaults.standard.set(latestVersion, forKey: Self.dismissedKey)
        }
    }

    /// Checks GitHub for a newer app release. Silent checks run at launch and only
    /// surface a popup when a version newer than the current build exists.
    func check(silent: Bool = false) async {
        guard !phase.isWorking else { return }
        phase = .checking
        latestVersion = ""
        releaseNotes = ""
        releasePageURL = nil
        showUpdatePopup = false
        defer { lastChecked = Date() }

        var request = URLRequest(url: Self.releaseAPIURL)
        request.timeoutInterval = 25
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Imbellis-iOS/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AppUpdateError.badResponse(-1)
            }
            if http.statusCode == 404 { throw AppUpdateError.noRelease }
            guard (200..<300).contains(http.statusCode) else {
                throw AppUpdateError.badResponse(http.statusCode)
            }
            let release: YtdlpRelease
            do {
                release = try JSONDecoder().decode(YtdlpRelease.self, from: data)
            } catch {
                throw AppUpdateError.decoding
            }
            let remote = YtdlpVersion(release.tagName)
            guard remote.isValid else { throw AppUpdateError.decoding }

            latestVersion = release.tagName
            releaseNotes = release.body.trimmingCharacters(in: .whitespacesAndNewlines)
            releasePageURL = URL(string: release.htmlUrl) ?? Self.releasesPageURL

            let current = YtdlpVersion(currentVersion)
            if current.isValid, remote > current {
                phase = .updateAvailable(release.tagName)
                let dismissed = UserDefaults.standard.string(forKey: Self.dismissedKey)
                showUpdatePopup = dismissed != release.tagName
            } else {
                phase = .upToDate(currentVersion)
            }
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = silent ? .idle : .failed(friendlyMessage(for: error))
        }
    }

    private func friendlyMessage(for error: Error) -> String {
        if let updateError = error as? AppUpdateError {
            return updateError.errorDescription ?? "Could not check for app updates."
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet: return "No internet connection."
            case NSURLErrorTimedOut: return "The update check timed out. Try again."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost: return "Could not reach GitHub. Check your connection."
            default: break
            }
        }
        return error.localizedDescription
    }
}
