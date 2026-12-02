import AppKit
import SwiftUI

struct LiveCaptionsSettingsPane: View {
    @ObservedObject private var settings = CaptionSettings.shared
    @ObservedObject private var controller = LiveCaptionController.shared

    var body: some View {
        Form {
            Section {
                Picker("Sursă", selection: $settings.source) {
                    Text("Microfon").tag("mic")
                    Text("Sunet sistem").tag("system")
                }
                LanguagePicker(title: "Limbă", selection: $settings.language,
                               inherit: (CaptionSettings.sameAsDictation, "La fel ca la dictare"))
                Toggle("Afișare instantanee", isOn: $settings.instant)
                Toggle("Majuscule", isOn: $settings.uppercase)
            } footer: {
                Text("Afișarea instantanee arată imediat textul încă nefinalizat; altfel apar doar frazele încheiate. Sunetul de sistem cere permisiunea Înregistrare ecran și audio.")
            }
            Section {
                Picker("Tradu în", selection: $settings.translateTo) {
                    Text("Fără traducere").tag("")
                    Divider()
                    ForEach(CaptionSettings.translationLanguages, id: \.model) { Text($0.label).tag($0.model) }
                }
                Toggle("Arată și textul original", isOn: $settings.showOriginal)
                    .disabled(settings.translateTo.isEmpty)
            } header: {
                Text("Traducere live")
            } footer: {
                Text("Fiecare frază încheiată e tradusă de modelul LLM local (Setări › Dictare), cu o întârziere de 1–3 secunde. Până sosește traducerea, fraza apare estompată în limba originală.")
            }
            Section("Aspect") {
                LabeledContent("Mărime text") {
                    HStack {
                        Slider(value: $settings.fontSize, in: 16...64, step: 1)
                        Text("\(Int(settings.fontSize)) pt").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                LabeledContent("Opacitate fundal") {
                    HStack {
                        Slider(value: $settings.backgroundOpacity, in: 0.1...1)
                        Text("\(Int(settings.backgroundOpacity * 100))%").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
            }
            Section {
                Button(controller.isRunning ? "Oprește subtitrarea live" : "Pornește subtitrarea live") { controller.toggle() }
                LabeledContent("Scurtătură") {
                    Text(AppSettings.shared.captionsShortcut?.display ?? "Fără")
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            } footer: { Text("Scurtătura se schimbă în Scurtături. Schimbarea sursei se aplică la următoarea pornire.") }
        }
        .formStyle(.grouped)
    }
}

struct WatchedFoldersSettingsPane: View {
    @ObservedObject private var watched = WatchedFolders.shared

    var body: some View {
        Form {
            Section {
                if watched.folders.isEmpty {
                    Text("Niciun folder urmărit.").foregroundStyle(.secondary)
                }
                ForEach(watched.folders) { folder in
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Brand.gradient)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(URL(fileURLWithPath: folder.path).lastPathComponent).lineLimit(1)
                            Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Toggle("Include subfoldere", isOn: Binding(get: { folder.recursive },
                                                                   set: { watched.setRecursive($0, for: folder) }))
                            .toggleStyle(.checkbox)
                        Button { watched.remove(folder) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Nu mai urmări folderul")
                    }
                }
                Button("Adaugă folder…") { choose() }
            } header: { Text("Foldere urmărite") } footer: {
                Text("Fișierele audio/video noi din aceste foldere sunt transcrise automat, după ce se termină copierea. Fișierele existente la adăugare sunt ignorate.")
            }
            Section {
                Picker("Export automat lângă fișier", selection: $watched.exportFormat) {
                    Text("Fără").tag("none")
                    Text("Text (TXT)").tag("txt")
                    Text("Subtitrare (SRT)").tag("srt")
                    Text("Markdown (MD)").tag("md")
                    Text("Subtitrare web (VTT)").tag("vtt")
                    Text("Pagină web (HTML)").tag("html")
                    Text("Document PDF").tag("pdf")
                    Text("Microsoft Word (DOCX)").tag("docx")
                    Text("Date (JSON)").tag("json")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Alege folderul de urmărit"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK { panel.urls.forEach(watched.add) }
    }
}
