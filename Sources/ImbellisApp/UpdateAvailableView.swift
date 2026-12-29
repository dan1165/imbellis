import SwiftUI

/// Popup shown when a newer GitHub release of Imbellis is available.
struct UpdateAvailableView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var manager: AppUpdateManager { app.appUpdate }

    var body: some View {
        NavigationStack {
            ZStack {
                ImbellisBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 38))
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Update available")
                                    .font(.appScreenTitle)
                                    .foregroundStyle(Theme.textPrimary)
                                Text("Imbellis \(manager.latestVersion) is available. You have \(manager.currentVersion).")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .imbellisCard(padding: 16, radius: 22)

                        if !manager.releaseNotes.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                SectionHeader("What's new", trailing: manager.latestVersion)
                                Text(manager.releaseNotes)
                                    .font(.footnote)
                                    .foregroundStyle(Theme.textSecondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .imbellisCard(padding: 16, radius: 22)
                        }

                        VStack(spacing: 10) {
                            Link(destination: manager.releasePageURL ?? AppUpdateManager.releasesPageURL) {
                                Label("Open GitHub release", systemImage: "arrow.up.right.square")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(ImbellisPrimaryButtonStyle(height: 48))

                            Button("Later") {
                                manager.dismissUpdatePopup()
                                dismiss()
                            }
                            .buttonStyle(ImbellisSecondaryButtonStyle(height: 44))
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Imbellis Update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        manager.dismissUpdatePopup()
                        dismiss()
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
        }
        .preferredColorScheme(app.settingsStore.settings.theme.colorScheme)
    }
}
