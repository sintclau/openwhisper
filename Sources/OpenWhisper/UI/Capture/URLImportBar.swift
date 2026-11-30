import SwiftUI

/// Home field: paste a YouTube link or a direct audio/video URL to download and transcribe it.
struct URLImportBar: View {
    @ObservedObject private var importer = URLImporter.shared
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField("Introdu un link YouTube sau un URL de fișier audio/video…", text: $text)
                    .textFieldStyle(.plain)
                    .onSubmit(submit)
                    .disabled(importer.isBusy)
                if importer.isBusy {
                    Button("Anulează") { importer.cancel() }.buttonStyle(.glass)
                } else {
                    Button("Transcrie", action: submit)
                        .buttonStyle(.glassProminent)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .cardBackground()

            if importer.isBusy {
                HStack(spacing: 10) {
                    if let f = importer.fraction { ProgressView(value: f).frame(maxWidth: 220) }
                    else { ProgressView().controlSize(.small) }
                    Text(importer.status).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            if let error = importer.error {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 4)
            }
        }
    }

    private func submit() {
        let value = text
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        importer.submit(value)
        if importer.error == nil { text = "" }
    }
}
