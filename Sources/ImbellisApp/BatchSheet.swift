import SwiftUI
import ImbellisCore

/// Compact preview shown on Home after several pasted links were analyzed.
struct BatchPreviewCard: View {
    let batch: BatchAnalysis
    let onChoose: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(batch.items.count == 1 ? "1 link ready" : "\(batch.items.count) links ready")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    if !batch.failures.isEmpty {
                        Text("\(batch.failures.count) could not be resolved")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Remove batch preview")
            }

            ForEach(batch.items.prefix(3)) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.isPlaylist ? "list.bullet" : "play.rectangle")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 18)
                    Text(item.title)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            if batch.items.count > 3 {
                Text("+ \(batch.items.count - 3) more")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 26)
            }

            Button(action: onChoose) {
                Label("Choose & download", systemImage: "checklist")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ImbellisPrimaryButtonStyle(height: 44))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .imbellisCard()
    }
}

/// Sheet for adding every resolved link in a multi-link analysis to the queue.
struct BatchSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let batch: BatchAnalysis

    @State private var mediaType: MediaType = .video

    private var plannedTasks: Int {
        batch.items.reduce(0) { total, item in
            guard let plan = item.suggestedPlan(mediaType: mediaType, settings: settings.settings) else { return total }
            if item.isPlaylist {
                if settings.settings.downloadPlaylist { return total + max(1, item.itemCount) }
                return total + 1
            }
            _ = plan
            return total + 1
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ImbellisBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Media type", selection: $mediaType) {
                            Text("Video").tag(MediaType.video)
                            Text("Audio only").tag(MediaType.audio)
                        }
                        .pickerStyle(.segmented)

                        ForEach(batch.items) { item in
                            itemCard(item)
                        }

                        if !batch.failures.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Could not resolve \(batch.failures.count) link\(batch.failures.count == 1 ? "" : "s")")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                ForEach(batch.failures.prefix(3), id: \.self) { failure in
                                    Text(failure)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .imbellisCard(padding: 12, radius: 18)
                        }

                        Button {
                            app.enqueueBatch(batch: batch, mediaType: mediaType, settings: settings.settings)
                            app.clearAnalysis()
                            dismiss()
                        } label: {
                            Label(plannedTasks <= 1 ? "Download" : "Download \(plannedTasks) items", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(ImbellisPrimaryButtonStyle(height: 50))
                        .disabled(plannedTasks == 0)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Batch download")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .preferredColorScheme(settings.settings.theme.colorScheme)
        .presentationDragIndicator(.visible)
    }

    private func itemCard(_ item: BatchItem) -> some View {
        let plan = item.suggestedPlan(mediaType: mediaType, settings: settings.settings)
        return HStack(alignment: .top, spacing: 11) {
            RemoteThumbnail(url: item.thumbnailURL, width: 92, height: 58, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.appCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Text(item.author)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if item.isPlaylist {
                        TagBadge(text: "PLAYLIST · \(item.itemCount)", tint: Theme.chipSelectedText)
                    }
                    if let plan {
                        TagBadge(text: plan.title, tint: Theme.textSecondary, background: Theme.surfaceHigh)
                    }
                }
                if let plan {
                    Text(plan.detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .imbellisCard(padding: 12, radius: 20)
    }
}
