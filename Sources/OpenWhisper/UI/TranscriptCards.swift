import AppKit
import SwiftUI

struct TranscriptCard: View {
    let item: TranscriptInfo
    var showDuration = false
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    AccentIconTile(systemImage: "waveform")
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.title).font(.headline).lineLimit(1)
                        if item.isFavorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) }
                        Text(DayGroups.time(item.date)).foregroundStyle(.secondary)
                        if showDuration {
                            Text(TimeFormat.short(item.duration)).font(.callout).foregroundStyle(.tertiary).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                if !item.preview.isEmpty {
                    Text(item.preview)
                        .font(.body)
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle())
    }
}

/// Day-grouped transcript cards with the shared context menu (open / rename / reveal / delete).
struct TranscriptCardList: View {
    let items: [TranscriptInfo]
    var showDuration = false
    /// false = flat list without day headers (used when sorting by duration).
    var grouped = true
    @ObservedObject private var library = TranscriptLibrary.shared
    @State private var renaming: TranscriptInfo?
    @State private var deleting: TranscriptInfo?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(grouped ? DayGroups.group(items, date: \.date) : [(title: "", items: items)], id: \.title) { group in
                if grouped { DayHeader(title: group.title) }
                ForEach(group.items) { item in card(item) }
            }
        }
        .transcriptManagementDialogs(renaming: $renaming, deleting: $deleting)
    }

    private func card(_ item: TranscriptInfo) -> some View {
        TranscriptCard(item: item, showDuration: showDuration) { library.selection = .transcript(item.id) }
            .draggable(FolderStore.dragPrefix + item.id)
            .contextMenu {
                Button("Deschide") { library.selection = .transcript(item.id) }
                Button(item.isFavorite ? "Elimină din favorite" : "Adaugă la favorite", systemImage: item.isFavorite ? "star.slash" : "star") {
                    library.setFavorite(item.id, !item.isFavorite)
                }
                Menu("Mută în folder") { FolderMenuItems(ids: [item.id], current: item.folderId) }
                Button("Redenumește…") { renaming = item }
                Button("Arată în Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([TranscriptStorage.audioURL(for: item.id)])
                }
                Divider()
                Button("Șterge…", role: .destructive) { deleting = item }
            }
    }
}
