import AppKit
import SwiftUI

struct MenuBarLabel: View {
    @ObservedObject private var controller = DictationController.shared

    var body: some View {
        switch controller.phase {
        case .idle: Image(systemName: "waveform")
        case .recording: Image(systemName: "record.circle.fill")
        case .processing: Image(systemName: "ellipsis.circle")
        }
    }
}

/// Polls the Whisper engine state so the native menu can show it.
@MainActor
final class EngineStatus: ObservableObject {
    static let shared = EngineStatus()
    @Published private(set) var state: TranscriptionEngine.State = .idle
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let s = await TranscriptionEngine.shared.state
                if self?.state != s { self?.state = s }
                try? await Task.sleep(nanoseconds: s == .ready ? 5_000_000_000 : 1_000_000_000)
            }
        }
    }
}

/// Content of the menu-bar extra. Rendered as a native NSMenu, so only Button/Menu/Text/Divider are used.
struct MenuBarContent: View {
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var engine = EngineStatus.shared
    @ObservedObject private var mlx = MLXServer.shared
    @ObservedObject private var captions = LiveCaptionController.shared
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(modelStatus).disabled(true)
        Text(cleanupStatus).disabled(true)
        Divider()

        Button(controller.phase == .recording ? "Oprește dictarea" : "Începe dictarea") { controller.toggle() }
            .menuShortcut(settings.dictationShortcut)
            .disabled(controller.phase == .processing)
        if settings.pushToTalkKey != .off {
            Text("Ține apăsat \(settings.pushToTalkKey.shortName) pentru push-to-talk").disabled(true)
        }

        Menu("Dictări recente") {
            if controller.history.isEmpty {
                Text("Nicio dictare încă")
            } else {
                ForEach(controller.history.prefix(10)) { entry in
                    Button(Self.truncated(entry.cleaned)) { controller.copy(entry.cleaned) }
                }
            }
        }
        Divider()

        Button(captions.isRunning ? "Oprește subtitrarea live" : "Subtitrare live") { captions.toggle() }
            .menuShortcut(settings.captionsShortcut)
        Button("Înregistrează ședință") {
            MainWindow.show(open: openWindow)
            CaptureCoordinator.shared.present(.meeting)
        }
        .menuShortcut(settings.meetingShortcut)
        Divider()

        Button("Deschide OpenWhisper") { MainWindow.show(open: openWindow) }
        Button("Importă fișier…") {
            MainWindow.show(open: openWindow)
            TranscriptLibrary.shared.chooseFiles()
        }
        Divider()

        SettingsLink { Text("Setări…") }
            .keyboardShortcut(",")
        Button("Ieșire") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var modelStatus: String {
        switch engine.state {
        case .idle, .loading: return "Se încarcă modelul…"
        case .ready: return "Model: gata"
        case .failed(let message): return "Model: eroare — \(message)"
        }
    }

    private var cleanupStatus: String {
        guard settings.cleanupEnabled else { return "Curățare: oprită" }
        guard settings.usesMLX else { return "Curățare: Ollama" }
        switch mlx.status {
        case .ready: return "Curățare: MLX gata"
        case .starting: return "Curățare: MLX se pornește…"
        case .stopped: return "Curățare: MLX oprit"
        case .notInstalled: return "Curățare: MLX neinstalat"
        case .failed: return "Curățare: MLX indisponibil"
        }
    }

    private static func truncated(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > 60 ? String(flat.prefix(60)) + "…" : flat
    }
}
