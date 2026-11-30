import AppKit
import SwiftUI

struct DictationSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var mlx = MLXServer.shared
    @AppStorage("cleanupMode") private var cleanupMode = DictationTextCleaner.Mode.prompt.rawValue
    @State private var trusted = DictationPaster.isTrusted
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                Toggle("Lipire automată după dictare", isOn: $settings.autoPaste)
                Toggle("Previzualizare live în timpul dictării", isOn: $settings.dictationLivePreview)
                LabeledContent("Accesibilitate") {
                    HStack(spacing: 6) {
                        Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(trusted ? .green : .orange)
                        Text(trusted ? "Activată" : "Neactivată")
                    }
                }
                if !trusted {
                    HStack {
                        Button("Cere acces") { DictationPaster.promptForAccess() }
                        Button("Deschide Setări Sistem") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            } header: { Text("Dictare") } footer: {
                if !trusted { Text("Fără Accesibilitate, textul dictat este doar copiat în clipboard.") }
            }

            Section {
                LanguagePicker(title: "Limbă dictare", selection: $settings.language)
                LanguagePicker(title: "Limbă transcrieri din fișiere", selection: $settings.transcriptLanguage)
                AllowedLanguagesRow()
            } header: { Text("Limbi") } footer: {
                Text("„Automat (limbile alese)” detectează doar între limbile permise (implicit română și engleză); „Automat (orice limbă)” nu are restricții. Parakeet își detectează singur limba.")
            }

            Section("Curățare text") {
                Toggle("Curăță textul cu un LLM local", isOn: $settings.cleanupEnabled)
                Picker("Mod", selection: $cleanupMode) {
                    ForEach(DictationTextCleaner.Mode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .disabled(!settings.cleanupEnabled)
                Picker("Backend", selection: $settings.llmBackend) {
                    Text("MLX (recomandat)").tag("mlx")
                    Text("Ollama").tag("ollama")
                }
                .onChange(of: settings.llmBackend) { mlx.restart() }
                if settings.usesMLX { mlxFields } else {
                    TextField("Model Ollama", text: $settings.ollamaModel)
                    TextField("Adresă Ollama", text: $settings.ollamaURL)
                }
                HStack {
                    Button("Testează conexiunea") { testConnection() }.disabled(testing)
                    if testing { ProgressView().controlSize(.small) }
                }
                if let testResult {
                    Text(testResult).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            trusted = DictationPaster.isTrusted
        }
    }

    @ViewBuilder private var mlxFields: some View {
        TextField("Model MLX", text: $settings.mlxModel).onSubmit { mlx.restart() }
        TextField("Port", value: $settings.mlxPort, format: .number.grouping(.never)).onSubmit { mlx.restart() }
        LabeledContent("Server") {
            HStack(spacing: 8) {
                Circle().fill(mlx.status.color).frame(width: 8, height: 8)
                Text(mlx.status.label)
                Button("Repornește") { mlx.restart() }
            }
        }
        if mlx.status == .notInstalled {
            Text("Instalează cu: brew install mlx-lm").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        Text("Alte modele: huggingface.co/mlx-community, ex. mlx-community/Qwen2.5-3B-Instruct-4bit pentru viteză.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func testConnection() {
        testing = true
        testResult = nil
        let url = settings.llmBaseURL
        let model = settings.llmModel
        Task {
            do {
                let models = try await DictationTextCleaner.listModels(baseURL: url)
                let found = models.contains { $0 == model || $0 == model + ":latest" }
                let list = models.isEmpty ? "niciun model instalat" : models.joined(separator: ", ")
                testResult = (found ? "Conectat. Modelul „\(model)” este disponibil.\n"
                                    : "Conectat, dar modelul „\(model)” nu a fost găsit.\n") + "Modele: \(list)"
            } catch {
                testResult = "Conexiune eșuată: \(error.localizedDescription)"
            }
            testing = false
        }
    }
}
