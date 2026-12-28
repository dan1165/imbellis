import SwiftUI
import ImbellisCore

@main
struct ImbellisApp: App {
    @State private var model = AppModel()
    @State private var router = Router()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.settingsStore)
                .environment(router)
                .tint(Theme.accent)
        }
    }
}

extension ThemeMode {
    /// Follow the iOS system appearance by default, matching Settings.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
