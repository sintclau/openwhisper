import SwiftUI

/// Progress of the file being processed (stage, progress bar, cancel).
struct JobCard: View {
    @ObservedObject var job: ImportJob
    var pending = 0
    var cancel: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            AccentIconTile(systemImage: "waveform")
            VStack(alignment: .leading, spacing: 6) {
                Text(job.name).font(.headline).lineLimit(1)
                Text("\(job.stage.rawValue + 1)/5 · \(job.stage.title)")
                    .font(.caption).foregroundStyle(.secondary)
                if let f = job.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
                if pending > 0 {
                    Text("\(pending) în așteptare").font(.caption).foregroundStyle(.secondary)
                }
            }
            Button("Anulează", role: .destructive, action: cancel)
                .buttonStyle(.glass)
        }
        .padding(14)
        .cardBackground()
    }
}

/// Sidebar "Coadă": active, waiting and finished imports.
struct QueueView: View {
    @ObservedObject private var library = TranscriptLibrary.shared

    var body: some View {
        Group {
            if library.job == nil, library.pending.isEmpty, library.finished.isEmpty {
                ContentUnavailableView("Nicio transcriere activă", systemImage: "list.bullet.rectangle",
                                       description: Text("Transcrierile active vor apărea aici."))
            } else {
                PageScroll(maxWidth: 760) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let job = library.job {
                            JobCard(job: job, pending: library.pending.count) { library.cancelImport() }
                        }
                        if !library.pending.isEmpty {
                            DayHeader(title: "În așteptare")
                            ForEach(library.pending) { item in
                                row(icon: "clock", tint: .secondary,
                                    title: item.meta?.title ?? item.url.deletingPathExtension().lastPathComponent, detail: "În așteptare")
                            }
                        }
                        if !library.finished.isEmpty {
                            DayHeader(title: "Finalizate")
                            ForEach(library.finished) { item in
                                row(icon: item.error == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                    tint: item.error == nil ? .green : .orange, title: item.name,
                                    detail: item.error ?? "Finalizat la \(DayGroups.time(item.date))") {
                                    if let id = item.transcriptID {
                                        Button("Deschide") { library.selection = .transcript(id) }
                                            .disabled(!library.items.contains { $0.id == id })
                                    } else if item.retry != nil {
                                        Button("Reîncearcă") { library.retry(item.id) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Coadă")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { library.clearFinished() } label: { Label("Șterge finalizate", systemImage: "checkmark.circle.badge.xmark") }
                    .disabled(library.finished.isEmpty)
            }
        }
    }

    private func row<Trailing: View>(icon: String, tint: Color, title: String, detail: String,
                                     @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(tint).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(12)
        .cardBackground(radius: 12)
    }
}
