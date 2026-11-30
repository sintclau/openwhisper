import AppKit
import SwiftUI

/// Exports chosen transcripts into a folder, in the chosen format.
struct BatchExportSheet: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var initialized = false
    @State private var result: String?
    @State private var options = ExportOptions.saved

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export în lot").font(.title2.weight(.semibold))
            Text("Alege transcrierile și formatul fișierelor exportate.")
                .foregroundStyle(.secondary)

            if library.items.isEmpty {
                ContentUnavailableView("Nicio transcriere", systemImage: "text.justify.leading")
                    .frame(height: 160)
            } else {
                List(library.items) { item in
                    Toggle(isOn: Binding(get: { selected.contains(item.id) },
                                         set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } })) {
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer()
                            Text(item.date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack {
                    Button("Selectează tot") { selected = Set(library.items.map(\.id)) }
                    Button("Deselectează tot") { selected = [] }
                    Spacer()
                    Text("\(selected.count) selectate").foregroundStyle(.secondary)
                }
                .buttonStyle(.link)
            }

            ExportOptionsForm(options: $options).frame(height: 290)

            if let result { Text(result).font(.callout).foregroundStyle(.secondary) }

            HStack {
                Spacer()
                Button("Închide") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Exportă…") { export() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            selected = Set(library.items.map(\.id))
        }
    }

    private func export() {
        let panel = NSOpenPanel()
        panel.title = "Alege folderul pentru export"
        panel.prompt = "Exportă"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        options.save()
        let count = library.export(ids: selected, to: folder, options: options)
        result = "\(count) fișiere exportate."
        if count > 0 { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }
}
