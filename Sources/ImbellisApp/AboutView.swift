import SwiftUI
import UIKit
import ImbellisCore

struct AboutView: View {
    @Environment(AppModel.self) private var app

    private var appVersion: String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Imbellis")
                        .font(.appScreenTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Link(destination: URL(string: "https://github.com/dan1165/imbellis")!) {
                        HStack(spacing: 9) {
                            Image(systemName: "link")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 28, height: 28)
                                .background(Theme.chipSelected, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("github.com/dan1165/imbellis")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Theme.surface)

            Section {
                LabeledContent("App version", value: appVersion)
                LabeledContent("Bundle identifier", value: Bundle.main.bundleIdentifier ?? "com.dan1165.imbellis")
                LabeledContent("Share Extension", value: "com.dan1165.imbellis.share")
                LabeledContent("yt-dlp", value: app.ytdlp.displayVersion)
                LabeledContent("Bundled yt-dlp", value: app.ytdlp.bundledVersion.isEmpty ? "Unknown" : app.ytdlp.bundledVersion)
                LabeledContent("Active yt-dlp source", value: app.ytdlp.hasUserArchive ? "\(app.ytdlp.updateChannelLabel) update" : "Bundled fallback")
                LabeledContent("Embedded Python", value: app.ytdlp.pythonVersion.isEmpty ? "CPython 3.13" : "CPython \(app.ytdlp.pythonVersion)")
                LabeledContent("TLS library", value: app.ytdlp.sslVersion.isEmpty ? "OpenSSL (embedded)" : app.ytdlp.sslVersion)
                LabeledContent("Download engine", value: "yt-dlp zipapp + SHA-256 verified updater")
                LabeledContent("FFmpeg", value: app.ytdlp.ffmpegVersion.isEmpty ? "In-process library" : "In-process \(app.ytdlp.ffmpegVersion)")
                LabeledContent("JavaScript runtime", value: app.ytdlp.jsRuntime.isEmpty ? "JavaScriptCore (in-process)" : app.ytdlp.jsRuntime)
                LabeledContent("Merging", value: "FFmpeg library (AVFoundation fallback)")
            } header: {
                SettingsSectionHeader("Engine")
            }
            .font(.footnote)
            .listRowBackground(Theme.surface)

            Section {
                Link(destination: URL(string: "https://github.com/yt-dlp/yt-dlp")!) {
                    SettingsRow(icon: "arrow.down.circle.fill", title: "yt-dlp", subtitle: "The extractor and downloader engine")
                }
                Link(destination: URL(string: "https://github.com/beeware/Python-Apple-support")!) {
                    SettingsRow(icon: "chevron.left.forwardslash.chevron.right", title: "Python-Apple-support", subtitle: "BeeWare · embedded CPython 3.13 for iOS")
                }
                Link(destination: URL(string: "https://github.com/tfourj/SwiftFFmpeg-iOS")!) {
                    SettingsRow(icon: "waveform.path.ecg.rectangle.fill", title: "SwiftFFmpeg-iOS", subtitle: "In-process FFmpeg CLI library")
                }
                Link(destination: URL(string: "https://curl.se/ca/cacert.pem")!) {
                    SettingsRow(icon: "lock.shield.fill", title: "Mozilla CA bundle", subtitle: "Trusted roots for embedded OpenSSL")
                }
                Link(destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!) {
                    SettingsRow(icon: "doc.text.fill", title: "GNU General Public License v3", subtitle: "Imbellis is free software")
                }
            } header: {
                SettingsSectionHeader("Credits and open-source licenses")
            } footer: {
                Text("Imbellis is an independent app and is not affiliated with YouTube, Google or any site supported by yt-dlp. Only download content you have the right to save, and respect each site's terms of service.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ImbellisBackground())
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.accent)
    }
}
