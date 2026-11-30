import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Format picker and content toggles shared by the single and batch export sheets.
struct ExportOptionsForm: View {
    @Binding var options: ExportOptions
    var translationAvailable = true
    var favoritesAvailable = true

    var body: some View {
        Form {
            Picker("Format", selection: $options.format) {
                ForEach(ExportFormat.allCases) { Text($0.title).tag($0) }
            }
            Section("Conținut") {
                Toggle("Include marcaje de timp", isOn: $options.includeTimestamps)
                    .disabled(options.format == .srt || options.format == .vtt || options.format == .json)
                Toggle("Include numele vorbitorilor", isOn: $options.includeSpeakers)
                Toggle("Îmbină paragrafele consecutive ale aceluiași vorbitor", isOn: $options.mergeSameSpeaker)
                if translationAvailable { Toggle("Folosește traducerea, dacă există", isOn: $options.useTranslation) }
                if favoritesAvailable { Toggle("Doar paragrafele favorite", isOn: $options.onlyFavorites) }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Export options for one open transcript, then a save panel.
struct ExportSheet: View {
    @ObservedObject var vm: TranscriptViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var options = ExportOptions.saved
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Exportă transcrierea").font(.title2.weight(.semibold))
            ExportOptionsForm(options: $options, translationAvailable: vm.transcript.translation != nil)
                .frame(height: 300)
            if failed { Text("Exportul a eșuat.").foregroundStyle(.red) }
            HStack {
                Button("Anulează") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if options.format.isText {
                    Button("Copiază") {
                        options.save()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(TranscriptExporter.render(vm.transcript, options: options), forType: .string)
                        dismiss()
                    }
                }
                Button("Exportă…", action: export).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear { if vm.transcript.translation != nil, vm.showTranslation { options.useTranslation = true } }
    }

    private func export() {
        options.save()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(vm.transcript.title).\(options.format.fileExtension)"
        panel.canCreateDirectories = true
        if let type = UTType(filenameExtension: options.format.fileExtension) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if TranscriptExporter.write(vm.transcript, options: options, to: url) { dismiss() } else { failed = true }
    }
}

/// One text file and/or audio track per speaker.
struct SpeakerExportSheet: View {
    @ObservedObject var vm: TranscriptViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var request = SpeakerExport.Request()
    @State private var audioOn = true
    @State private var audioFormat = SpeakerExport.AudioFormat.wav
    @State private var progress: Double?
    @State private var message: String?

    private var speakers: [String] { SpeakerExport.speakers(in: vm.transcript) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export pe vorbitori").font(.title2.weight(.semibold))
            Text("Câte un fișier pentru fiecare vorbitor (\(speakers.count)): \(speakers.joined(separator: ", ")). Pistele audio păstrează durata originală, cu liniște în afara replicilor, ca într-un multitrack de podcast.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                Toggle("Fișier text (TXT) per vorbitor", isOn: $request.text)
                Toggle("Include marcaje de timp în text", isOn: $request.timestamps).disabled(!request.text)
                Toggle("Pistă audio per vorbitor", isOn: $audioOn)
                Picker("Format audio", selection: $audioFormat) {
                    ForEach(SpeakerExport.AudioFormat.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!audioOn)
            }
            .formStyle(.grouped).scrollDisabled(true).frame(height: 200)
            if let progress { ProgressView(value: progress) }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Închide") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Exportă…", action: start)
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .disabled(progress != nil || (!request.text && !audioOn))
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func start() {
        let panel = NSOpenPanel()
        panel.title = "Alege folderul pentru export"
        panel.prompt = "Exportă"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        var req = request
        req.audio = audioOn ? audioFormat : nil
        let transcript = vm.transcript
        progress = 0
        message = nil
        Task {
            let result = await Task.detached { () -> Result<[URL], Error> in
                Result { try SpeakerExport.export(transcript, request: req, to: folder) { p in Task { @MainActor in progress = p } } }
            }.value
            progress = nil
            switch result {
            case .success(let files):
                message = "\(files.count) fișiere exportate."
                if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
            case .failure(let error):
                message = "Exportul a eșuat: \(error.localizedDescription)"
            }
        }
    }
}
