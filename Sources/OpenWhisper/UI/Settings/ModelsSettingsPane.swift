import SwiftUI

struct ModelsSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var engine = EngineStatus.shared
    @State private var refreshTick = 0
    @State private var confirmDelete: WhisperModelInfo?
    @ObservedObject private var monitor = ResourceMonitor.shared
    @ObservedObject private var mlx = MLXServer.shared

    var body: some View {
        let _ = refreshTick  // re-evaluate download state on the timer
        Form {
            Section("În memorie") { loadedRows }
            Section {
                usageRow("OpenWhisper", monitor.app)
                if settings.usesMLX { usageRow("Server LLM (mlx_lm)", monitor.llm) }
                if let g = monitor.systemGPU {
                    LabeledContent("GPU total (toate aplicațiile)") { Text("\(Int(g.rounded())) %").monospacedDigit() }
                }
            } header: {
                Text("Consum resurse")
            } footer: {
                Text("CPU în procente dintr-un nucleu, ca în Monitorul de activitate. Memoria include modelele încărcate. Whisper rulează mai ales pe Neural Engine, al cărui consum macOS nu îl raportează per aplicație.")
            }
            Section {
                ForEach(WhisperModels.all) { model in row(model) }
            } header: {
                Text("Modele de transcriere")
            } footer: {
                Text("Modelul activ se folosește pentru dictare și transcrieri. Parakeet v3 detectează singur limba și ignoră setările de limbă. Un model nedescărcat se descarcă la prima utilizare.")
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refreshTick += 1 }
        .onAppear { monitor.begin() }
        .onDisappear { monitor.end() }
        .confirmationDialog("Ștergi modelul?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            presenting: confirmDelete) { model in
            Button("Șterge „\(model.title)”", role: .destructive) {
                try? FileManager.default.removeItem(at: model.folder)
                refreshTick += 1
            }
            Button("Anulează", role: .cancel) {}
        } message: { model in Text("Se eliberează \(model.sizeHint). Îl poți descărca din nou oricând.") }
    }

    @ViewBuilder private var loadedRows: some View {
        if let id = TranscriptionEngine.loadedModelSnapshot, let model = WhisperModels.all.first(where: { $0.id == id }) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title)
                    Text("Transcriere · ≈ \(ResourceMonitor.bytes(ResourceMonitor.folderSize(model.folder)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Eliberează") { Task { await TranscriptionEngine.shared.unload() } }
                    .help("Scoate modelul din memorie; se încarcă din nou la următoarea dictare sau transcriere")
            }
        } else {
            LabeledContent("Model de transcriere") {
                Text(engine.state == .loading ? "Se încarcă…" : "Neîncărcat").foregroundStyle(.secondary)
            }
        }
        if settings.usesMLX {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.mlxModel.split(separator: "/").last.map(String.init) ?? settings.mlxModel)
                    Text(mlx.status == .ready
                         ? "LLM · \(monitor.llm.map { ResourceMonitor.bytes($0.memory) } ?? "—") în RAM"
                         : "LLM · \(mlx.status.label)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if mlx.status == .ready || mlx.status == .starting {
                    Button("Oprește") { mlx.stop() }
                        .help("Oprește serverul LLM; pornește din nou la următoarea curățare de text sau cerere AI")
                }
            }
        }
    }

    private func usageRow(_ title: String, _ u: ResourceMonitor.Usage?) -> some View {
        LabeledContent(title) {
            if let u {
                HStack(spacing: 14) {
                    Text("CPU \(Int(u.cpu.rounded())) %")
                    Text("RAM \(ResourceMonitor.bytes(u.memory))")
                    Text("GPU " + (u.gpu.map { "\(Int($0.rounded())) %" } ?? "—"))
                }
                .monospacedDigit()
            } else {
                Text("nu rulează").foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ model: WhisperModelInfo) -> some View {
        let active = settings.whisperModel == model.id
        let downloaded = model.isDownloaded
        return HStack(spacing: 10) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                Text("\(model.note) · \(model.sizeHint)").font(.caption).foregroundStyle(.secondary)
                Text(status(model, active: active, downloaded: downloaded))
                    .font(.caption).foregroundStyle(downloaded ? .green : .secondary)
            }
            Spacer(minLength: 8)
            if !active {
                Button("Folosește") {
                    settings.whisperModel = model.id
                    Task { try? await TranscriptionEngine.shared.prepare() }
                }
                if downloaded {
                    Button("Șterge", role: .destructive) { confirmDelete = model }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func status(_ model: WhisperModelInfo, active: Bool, downloaded: Bool) -> String {
        if active, engine.state == .loading || engine.state == .idle, !downloaded { return "Se descarcă…" }
        if active, case .failed(let message) = engine.state { return "Eroare: \(message)" }
        return downloaded ? "Descărcat" : "Nedescărcat"
    }
}
