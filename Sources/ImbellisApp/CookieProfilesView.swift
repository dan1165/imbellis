import SwiftUI
import UniformTypeIdentifiers
import ImbellisCore

private enum CookieSheet: Identifiable {
    case login(CookieProfile)
    var id: String {
        switch self {
        case .login(let profile): return "login-\(profile.id.uuidString)"
        }
    }
}

struct CookieProfilesView: View {
    @Environment(AppModel.self) private var app
    @Environment(SettingsStore.self) private var store

    @State private var sheet: CookieSheet?
    @State private var showNewLoginAlert = false
    @State private var newLoginName = ""
    @State private var newLoginURL = "https://www.youtube.com"

    @State private var showFileImporter = false
    @State private var pendingImportContent: String?
    @State private var importName = ""
    @State private var showImportNameAlert = false

    @State private var renameTarget: CookieProfile?
    @State private var renameText = ""
    @State private var showRenameAlert = false

    @State private var deleteTarget: CookieProfile?
    @State private var showDeleteDialog = false

    var body: some View {
        Form {
            Section {
                Text("Cookie profiles let yt-dlp download sign-in-required, age-gated or members-only content. Sign in with the in-app browser and Imbellis exports the captured cookies in Netscape format to its private Application Support folder. Cookies are only sent to the site being analyzed or downloaded.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Theme.surface)

            Section {
                if app.cookieProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("No cookie profiles yet")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Sign in to a site below, or import a cookies.txt file exported from a browser.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 2)
                } else {
                    ForEach(app.cookieProfiles) { profile in
                        profileRow(profile)
                    }
                }
            } header: {
                SettingsSectionHeader("Profiles")
            } footer: {
                Text("The checkmark marks the profile used for downloads. Turn “Send cookies with requests” on in Network & advanced to actually send it. Sign-in sessions live in the app's WebKit data store until you delete the app.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                Button {
                    newLoginName = ""
                    newLoginURL = "https://www.youtube.com"
                    showNewLoginAlert = true
                } label: {
                    Label("Sign in to a site", systemImage: "safari")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
                Button {
                    showFileImporter = true
                } label: {
                    Label("Import cookies.txt", systemImage: "doc.badge.plus")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
            } header: {
                SettingsSectionHeader("Add profile")
            } footer: {
                Text("Import expects the Netscape cookies.txt format (tab-separated columns). Signing in is usually easier: open the site's login page, sign in, then tap Capture cookies.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ImbellisBackground())
        .navigationTitle("Cookies")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.accent)
        .sheet(item: $sheet) { active in
            switch active {
            case .login(let profile):
                CookieLoginView(profile: profile) { content in
                    app.saveCapturedCookies(profileID: profile.id, content: content)
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.plainText, .data]
        ) { result in
            handleImport(result)
        }
        .alert("Sign in to a site", isPresented: $showNewLoginAlert) {
            TextField("Profile name", text: $newLoginName)
            TextField("Login page URL", text: $newLoginURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Continue") { startLogin() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Imbellis opens the login page in an in-app browser. After you sign in, tap Capture cookies to save the profile.")
        }
        .alert("Name this cookie profile", isPresented: $showImportNameAlert) {
            TextField("Profile name", text: $importName)
            Button("Import") {
                if let content = pendingImportContent {
                    app.importCookieProfile(name: importName, content: content)
                }
                pendingImportContent = nil
            }
            Button("Cancel", role: .cancel) {
                pendingImportContent = nil
            }
        } message: {
            Text("The cookies are stored in Imbellis's private Application Support folder and selected for future requests.")
        }
        .alert("Rename cookie profile", isPresented: $showRenameAlert) {
            TextField("Profile name", text: $renameText)
            Button("Save") {
                if let target = renameTarget {
                    app.renameCookieProfile(target.id, to: renameText)
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) {
                renameTarget = nil
            }
        }
        .confirmationDialog(
            "Delete cookie profile?",
            isPresented: $showDeleteDialog,
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { profile in
            Button("Delete “\(profile.name)”", role: .destructive) {
                app.deleteCookieProfile(profile.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("The saved cookies for “\(profile.name)” will be removed from this iPhone.")
        }
    }

    private func profileRow(_ profile: CookieProfile) -> some View {
        let hasCookies = app.cookieFileExists(for: profile)
        let isActive = store.settings.cookieProfileID == profile.id && hasCookies && store.settings.cookiesEnabled
        return HStack(spacing: 8) {
            Button {
                app.selectCookieProfile(profile.id)
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                HStack(alignment: .center, spacing: 11) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isActive ? Theme.accent : Theme.textSecondary.opacity(hasCookies ? 0.8 : 0.4))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(hasCookies ? Theme.textPrimary : Theme.textSecondary)
                                .lineLimit(1)
                            if isActive {
                                TagBadge(text: "ACTIVE")
                            }
                        }
                        Text(detailText(profile, hasCookies: hasCookies))
                            .font(.caption)
                            .foregroundStyle(hasCookies ? Theme.textSecondary : Theme.warning)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasCookies)

            Menu {
                if !profile.loginURL.isEmpty {
                    Button {
                        sheet = .login(profile)
                    } label: {
                        Label(hasCookies ? "Sign in again" : "Sign in and capture", systemImage: "safari")
                    }
                }
                Button {
                    renameTarget = profile
                    renameText = profile.name
                    showRenameAlert = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    deleteTarget = profile
                    showDeleteDialog = true
                } label: {
                    Label("Delete profile", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(Theme.surfaceHigh, in: Circle())
            }
            .accessibilityLabel("Actions for \(profile.name)")
        }
    }

    private func detailText(_ profile: CookieProfile, hasCookies: Bool) -> String {
        var parts: [String] = []
        if hasCookies {
            parts.append("Updated \(DisplayFormat.relativeDate(profile.updatedAt))")
        } else {
            parts.append("No cookies captured yet — use ⋯ to sign in")
        }
        if !profile.loginURL.isEmpty, let host = URL(string: profile.loginURL)?.host {
            parts.append(host)
        }
        return parts.joined(separator: " · ")
    }

    private func startLogin() {
        let rawURL = newLoginURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let loginURL: URL
        if rawURL.isEmpty {
            loginURL = URL(string: "https://www.youtube.com")!
        } else if let normalized = URLTools.normalize(rawURL) {
            loginURL = normalized
        } else {
            app.showBanner("Enter a valid http(s) login page URL.", style: .error)
            return
        }
        let name = newLoginName.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = app.createCookieProfile(name: name.isEmpty ? "Cookie profile" : name, loginURL: loginURL.absoluteString)
        // Let the alert finish dismissing before presenting the browser sheet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            sheet = .login(profile)
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            app.showBanner("The file could not be opened.", style: .error)
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                app.showBanner("The file could not be read.", style: .error)
                return
            }
            let content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            guard NetscapeCookies.looksValid(content) else {
                app.showBanner("That file is not a Netscape cookies.txt file (tab-separated columns were not found).", style: .error)
                return
            }
            pendingImportContent = content
            let base = url.deletingPathExtension().lastPathComponent
            importName = base.isEmpty ? "Imported cookies" : base
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                showImportNameAlert = true
            }
        }
    }
}
