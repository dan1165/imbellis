import SwiftUI
import ImbellisCore

private struct TemplateEditorContext: Identifiable {
    let id = UUID()
    let templateID: UUID?
}

struct TemplateListView: View {
    @Environment(AppModel.self) private var app

    @State private var editorContext: TemplateEditorContext?
    @State private var deleteTarget: CommandTemplate?
    @State private var showDeleteDialog = false
    @State private var showResetDialog = false

    var body: some View {
        Form {
            Section {
                Text("Templates are reusable yt-dlp argument lists, like Imbellis's custom commands. Choose one in the configure sheet to run it instead of the standard download. Files are saved to Imbellis/Commands unless the template sets its own output path.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Theme.surface)

            Section {
                if app.templates.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("No command templates")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Tap + to create one, or restore the starter templates from the menu.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    ForEach(app.templates) { template in
                        Button {
                            editorContext = TemplateEditorContext(templateID: template.id)
                        } label: {
                            HStack(alignment: .top, spacing: 11) {
                                Image(systemName: "terminal.fill")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.chipSelected, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(template.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Theme.textPrimary)
                                        .multilineTextAlignment(.leading)
                                    Text(template.template)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.textSecondary.opacity(0.7))
                                    .padding(.top, 6)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                editorContext = TemplateEditorContext(templateID: template.id)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            Button {
                                app.saveTemplate(CommandTemplate(
                                    name: "\(template.name) copy",
                                    template: template.template
                                ))
                            } label: {
                                Label("Duplicate", systemImage: "plus.square.on.square")
                            }
                            Button(role: .destructive) {
                                deleteTarget = template
                                showDeleteDialog = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                SettingsSectionHeader("Templates")
            } footer: {
                Text("FFmpeg is linked in-process, so templates can merge formats, extract or convert audio (-x), remux or recode video, embed thumbnails/subtitles/metadata and remove SponsorBlock segments. Operations that launch arbitrary external programs (for example --exec) cannot run on iOS.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ImbellisBackground())
        .navigationTitle("Command templates")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.accent)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editorContext = TemplateEditorContext(templateID: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("New command template")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showResetDialog = true
                    } label: {
                        Label("Restore starter templates", systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(Theme.textPrimary)
                }
                .accessibilityLabel("Template options")
            }
        }
        .sheet(item: $editorContext) { context in
            TemplateEditorView(templateID: context.templateID)
        }
        .confirmationDialog(
            "Delete command template?",
            isPresented: $showDeleteDialog,
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { template in
            Button("Delete “\(template.name)”", role: .destructive) {
                app.deleteTemplate(template)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Queued downloads keep their own snapshot of the template and are not affected.")
        }
        .confirmationDialog(
            "Restore starter templates?",
            isPresented: $showResetDialog,
            titleVisibility: .visible
        ) {
            Button("Restore starters", role: .destructive) {
                app.resetTemplates()
                app.showBanner("Starter templates restored", style: .info)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces your template list with the two starter templates. It does not affect queued or completed downloads.")
        }
    }
}

struct TemplateEditorView: View {
    let templateID: UUID?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var templateText = ""
    @State private var loaded = false

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !templateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Template name", text: $name)
                        .font(.subheadline)
                } header: {
                    SettingsSectionHeader("Label")
                }
                .listRowBackground(Theme.surface)

                Section {
                    TextEditor(text: $templateText)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 160)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } header: {
                    SettingsSectionHeader("Command template")
                } footer: {
                    Text("Arguments are passed to yt-dlp. Imbellis appends the URL, an output folder (Imbellis/Commands) and any cookie, archive or filename options. Use -o to choose filenames. FFmpeg post-processing (merging, -x, --remux-video, --embed-thumbnail, --embed-subs, metadata) runs in-process; commands that require an external executable such as --exec cannot run on iOS.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .listRowBackground(Theme.surface)

                Section {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(CommandTemplate.shortcuts, id: \.self) { token in
                            Button {
                                appendToken(token)
                            } label: {
                                Text(token)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.textPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Theme.outline.opacity(0.7), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    SettingsSectionHeader("Shortcuts")
                } footer: {
                    Text("Tap a shortcut to append it on a new line, then edit the arguments as needed. Shortcuts only insert text; they do not run anything until you save and use the template.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(ImbellisBackground())
            .navigationTitle(templateID == nil ? "New template" : "Edit template")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(canSave ? Theme.accent : Theme.textSecondary)
                        .disabled(!canSave)
                }
            }
            .onAppear(perform: loadIfNeeded)
        }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let templateID, let existing = app.templates.first(where: { $0.id == templateID }) else { return }
        name = existing.name
        templateText = existing.template
    }

    private func appendToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if templateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            templateText = trimmed
        } else if templateText.hasSuffix("\n") {
            templateText += trimmed
        } else {
            templateText += "\n" + trimmed
        }
    }

    private func save() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTemplate = templateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanTemplate.isEmpty else { return }
        if let templateID, var existing = app.templates.first(where: { $0.id == templateID }) {
            existing.name = cleanName
            existing.template = cleanTemplate
            app.saveTemplate(existing)
        } else {
            app.saveTemplate(CommandTemplate(name: cleanName, template: cleanTemplate))
        }
        dismiss()
    }
}
