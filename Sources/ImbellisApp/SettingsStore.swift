import Foundation
import Observation
import ImbellisCore

@MainActor
@Observable
final class SettingsStore {
    private static let defaultsKey = "imbellis.settings.v1"

    var settings: ImbellisSettings {
        didSet {
            if settings != oldValue { save() }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(ImbellisSettings.self, from: data) {
            settings = decoded
        } else {
            settings = ImbellisSettings()
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func reset() {
        settings = ImbellisSettings()
    }
}

enum AppTab: Hashable {
    case home
    case downloads
    case settings
}

@MainActor
@Observable
final class Router {
    var tab: AppTab = .home
    /// Set by a `imbellis://` deep link; HomeView consumes it, fills the field, and analyzes.
    var pendingURL: String?
}
