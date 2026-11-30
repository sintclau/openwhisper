import SwiftUI

/// "Șterse recent": transcripts moved to the trash, kept 30 days.
struct TrashView: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @State private var confirmEmpty = false
    @State private var deleting: TrashedTranscript?

    var body: some View {
        Group {
            if library.trash.isEmpty {
                ContentUnavailableView("Nimic șters recent", systemImage: "trash",
                                       description: Text("Transcrierile șterse apar aici timp de \(TranscriptStorage.trashRetentionDays) de zile."))
            } else {
                PageScroll {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Text("Elementele se șterg definitiv după \(TranscriptStorage.trashRetentionDays) de zile.")
                            .foregroundStyle(.secondary).padding(.leading, 6)
                        ForEach(library.trash) { entry in row(entry) }
                    }
                }
            }
        }
        .navigationTitle("Șterse recent")
        .navigationSubtitle("\(library.trash.count) elemente")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) { confirmEmpty = true } label: { Label("Golește coșul", systemImage: "trash") }
                    .disabled(library.trash.isEmpty)
            }
        }
        .confirmationDialog("Golești coșul?", isPresented: $confirmEmpty) {
            Button("Golește coșul", role: .destructive) { library.emptyTrash() }
            Button("Anulează", role: .cancel) {}
        } message: { Text("Toate transcrierile din coș vor fi șterse definitiv.") }
        .confirmationDialog("Ștergi definitiv?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { entry in
            Button("Șterge definitiv „\(entry.info.title)”", role: .destructive) { library.deletePermanently(entry.id) }
            Button("Anulează", role: .cancel) {}
        } message: { _ in Text("Acțiunea nu poate fi anulată.") }
    }

    private func row(_ entry: TrashedTranscript) -> some View {
        let left = max(0, TranscriptStorage.trashRetentionDays
            - (Calendar.current.dateComponents([.day], from: entry.deletedAt, to: Date()).day ?? 0))
        return HStack(spacing: 12) {
            AccentIconTile(systemImage: "waveform").opacity(0.6)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.info.title).font(.headline).lineLimit(1)
                Text("Șters \(entry.deletedAt.formatted(date: .abbreviated, time: .shortened)) · se șterge definitiv în \(left) zile")
                    .font(.caption).foregroundStyle(.secondary)
                if !entry.info.preview.isEmpty {
                    Text(entry.info.preview).lineLimit(1).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Button("Restaurează") { library.restore(entry.id) }
            Button("Șterge definitiv", role: .destructive) { deleting = entry }
        }
        .padding(14)
        .cardBackground()
    }
}
