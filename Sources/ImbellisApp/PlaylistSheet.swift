import SwiftUI
import UIKit
import ImbellisCore

struct PlaylistSheet: View {
    let playlist: PlaylistInfo
    let sourceURL: String
    let onDownload: ([Int]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs = Set<String>()
    @State private var didPreselect = false

    private var selectedIndices: [Int] {
        playlist.entries.enumerated().compactMap { index, entry in
            selectedIDs.contains(entry.id) ? index + 1 : nil
        }
    }

    private var allSelected: Bool {
        !playlist.entries.isEmpty && selectedIDs.count == playlist.entries.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    Text("Choose what to download from this playlist. Format and download options come next.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 4)

                    LazyVStack(spacing: 10) {
                        ForEach(Array(playlist.entries.enumerated()), id: \.element.id) { index, entry in
                            row(entry: entry, index: index + 1, isSelected: selectedIDs.contains(entry.id))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .imbellisScreenBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .accessibilityLabel("Close playlist")
                }
                ToolbarItem(placement: .principal) {
                    Text("\(selectedIDs.count) selected")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Download") {
                        let indices = selectedIndices
                        guard !indices.isEmpty else { return }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onDownload(indices)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selectedIDs.isEmpty ? Theme.textSecondary : Theme.accent)
                    .disabled(selectedIDs.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomBar
            }
        }
        .onAppear {
            guard !didPreselect else { return }
            didPreselect = true
            selectedIDs = Set(playlist.entries.map(\.id))
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteThumbnail(url: playlist.entries.first?.thumbnailURL, width: 104, height: 68, cornerRadius: 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Text(playlist.author)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Text("\(playlist.playlistCount) items · \(playlist.entries.count) loaded")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .imbellisCard(padding: 12, radius: 20)
    }

    private func row(entry: PlaylistEntryInfo, index: Int, isSelected: Bool) -> some View {
        Button {
            if isSelected {
                selectedIDs.remove(entry.id)
            } else {
                selectedIDs.insert(entry.id)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(alignment: .center, spacing: 11) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
                ZStack(alignment: .bottomTrailing) {
                    RemoteThumbnail(url: entry.thumbnailURL, width: 108, height: 62, cornerRadius: 11)
                    if let duration = DisplayFormat.duration(entry.duration).nonEmpty {
                        Text(duration)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(entry.author)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                isSelected ? Theme.chipSelected.opacity(0.55) : Theme.surface,
                in: RoundedRectangle(cornerRadius: 17, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent.opacity(0.45) : Theme.outline.opacity(0.5), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Item \(index), \(entry.title)")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                if allSelected {
                    selectedIDs.removeAll()
                } else {
                    selectedIDs = Set(playlist.entries.map(\.id))
                }
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: allSelected ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(allSelected ? Theme.accent : Theme.textSecondary)
                    Text(allSelected ? "Clear all" : "Select all")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Text("\(selectedIDs.count) of \(playlist.entries.count) selected")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.outline.opacity(0.6)).frame(height: 0.7)
        }
    }
}
