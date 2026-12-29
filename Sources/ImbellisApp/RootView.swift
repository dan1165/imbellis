import SwiftUI
import ImbellisCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsStore.self) private var settings
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var didStartBootstrap = false

    var body: some View {
        @Bindable var router = router

        ZStack(alignment: .top) {
            TabView(selection: $router.tab) {
                HomeView()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(AppTab.home)

                DownloadsView()
                    .tabItem { Label("Downloads", systemImage: "arrow.down.circle.fill") }
                    .badge(model.activeCount + model.queuedCount)
                    .tag(AppTab.downloads)

                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                    .tag(AppTab.settings)
            }
            .tint(Theme.accent)

            if let banner = model.banner {
                BannerView(banner: banner) {
                    model.dismissBanner()
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(10)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.banner)
        .preferredColorScheme(settings.settings.theme.colorScheme)
        .task {
            guard !didStartBootstrap else { return }
            didStartBootstrap = true
            await model.bootstrap()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                model.persistNow()
            }
        }
        .onOpenURL { url in
            if let target = URLTools.extractSharedURL(from: url) {
                router.pendingURL = target
                router.tab = .home
            } else {
                model.showBanner("That Imbellis link did not contain a video URL.", style: .error)
            }
        }
        .sheet(isPresented: Binding(
            get: { model.appUpdate.showUpdatePopup },
            set: { isPresented in
                if !isPresented { model.appUpdate.dismissUpdatePopup() }
            }
        )) {
            UpdateAvailableView()
                .environment(model)
                .environment(model.settingsStore)
        }
    }
}

struct BannerView: View {
    let banner: Banner
    let onDismiss: () -> Void

    private var icon: String {
        switch banner.style {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var foreground: Color {
        switch banner.style {
        case .info: return Theme.textPrimary
        case .success: return Theme.success
        case .error: return Theme.error
        }
    }

    private var background: Color {
        switch banner.style {
        case .info: return Theme.infoContainer
        case .success: return Theme.successContainer
        case .error: return Theme.errorContainer
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(foreground)
                .font(.subheadline.weight(.semibold))
                .padding(.top, 1)
            Text(banner.text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(foreground.opacity(0.25), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 6)
    }
}
