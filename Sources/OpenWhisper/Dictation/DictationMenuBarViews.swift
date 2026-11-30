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

/// Menu-bar panel: dictation first, then the other capture actions, recent dictations, model status.
struct MenuBarContent: View {
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var engine = EngineStatus.shared
    @ObservedObject private var mlx = MLXServer.shared
    @ObservedObject private var captions = LiveCaptionController.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var monitor = ResourceMonitor.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var copiedId: UUID?
    /// App that was in front when the panel opened: dictated text goes there, not into OpenWhisper.
    @State private var previousApp: NSRunningApplication?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            dictationButton
            section("Captură") {
                MenuRow(symbol: captions.isRunning ? "captions.bubble.fill" : "captions.bubble",
                        title: captions.isRunning ? "Oprește subtitrarea live" : "Subtitrare live",
                        detail: "Text în timp real, peste orice aplicație",
                        trailing: settings.captionsShortcut?.display, active: captions.isRunning) {
                    close(); captions.toggle()
                }
                MenuDivider()
                MenuRow(symbol: "person.2.wave.2", title: "Înregistrează o ședință",
                        detail: "Microfon + sunetul sistemului, cu vorbitori",
                        trailing: settings.meetingShortcut?.display) {
                    close(); MainWindow.show(open: openWindow); CaptureCoordinator.shared.present(.meeting)
                }
                MenuDivider()
                MenuRow(symbol: "doc.badge.plus", title: "Transcrie un fișier",
                        detail: "Audio sau video de pe Mac") {
                    close(); MainWindow.show(open: openWindow); TranscriptLibrary.shared.chooseFiles()
                }
                MenuDivider()
                MenuRow(symbol: "rectangle.stack", title: "Deschide biblioteca",
                        detail: "Toate transcrierile și dictările") {
                    close(); MainWindow.show(open: openWindow)
                }
            }
            section("Dictări recente", action: controller.history.isEmpty ? nil : ("Vezi toate", {
                close(); TranscriptLibrary.shared.selection = .dictations; MainWindow.show(open: openWindow)
            })) {
                if controller.history.isEmpty {
                    Text("Dictările tale apar aici. Click pe una o copiază.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                } else {
                    ForEach(Array(controller.history.prefix(3).enumerated()), id: \.element.id) { i, entry in
                        if i > 0 { MenuDivider() }
                        recentRow(entry)
                    }
                }
            }
            section("Stare") {
                StatusRow(color: engineColor, title: WhisperModels.title(for: settings.whisperModel),
                          detail: "Transcriere · \(engineText)")
                MenuDivider()
                StatusRow(color: cleanupColor, title: cleanupTitle, detail: "Curățare text · \(cleanupText)")
                if let app = monitor.app {
                    MenuDivider()
                    StatusRow(color: .secondary, symbol: "gauge.with.dots.needle.33percent", title: "Consum OpenWhisper",
                              detail: "CPU \(Int(app.cpu.rounded())) % · RAM \(ResourceMonitor.bytes(app.memory + (monitor.llm?.memory ?? 0)))"
                                + (monitor.llm != nil ? " cu LLM" : ""))
                }
            }
            HStack(spacing: 10) {
                FooterButton(symbol: "gearshape", title: "Setări") {
                    close(); NSApp.activate(); openSettings()
                }
                FooterButton(symbol: "power", title: "Ieșire") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(Self.panelBackground)
        .onAppear {
            monitor.begin()
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        }
        .onDisappear { monitor.end() }
    }

    /// Near-white over the system material in light mode; the normal dark window colour in dark mode.
    private static let panelBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.windowBackgroundColor.withAlphaComponent(0.6)
            : NSColor.white.withAlphaComponent(0.82)
    })

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 10) {
            AccentIconTile(systemImage: "waveform", size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("OpenWhisper").font(.headline)
                Text(headline).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private var dictationButton: some View {
        let recording = controller.phase == .recording
        let busy = controller.phase == .processing
        return Button {
            close()
            guard controller.phase == .idle, let app = previousApp else { controller.toggle(); return }
            app.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { controller.toggle() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: recording ? "stop.fill" : (busy ? "ellipsis" : "mic.fill"))
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording ? "Oprește dictarea" : (busy ? "Se procesează…" : "Începe dictarea"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(dictationHint).font(.caption).opacity(0.85).lineLimit(1)
                }
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(recording ? AnyShapeStyle(Color.red.gradient) : AnyShapeStyle(Brand.gradient),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func recentRow(_ entry: DictationEntry) -> some View {
        Button {
            controller.copy(entry.cleaned)
            copiedId = entry.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copiedId == entry.id { copiedId = nil } }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(entry.cleaned.replacingOccurrences(of: "\n", with: " "))
                    .font(.callout).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if copiedId == entry.id {
                    Label("Copiat", systemImage: "checkmark").labelStyle(.titleAndIcon)
                        .font(.caption.weight(.semibold)).foregroundStyle(.green)
                } else {
                    Text(entry.date, format: .relative(presentation: .named))
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowButtonStyle())
        .help("Copiază în clipboard")
    }

    private func section<Content: View>(_ title: String, action: (String, () -> Void)? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(0.6)
                Spacer()
                if let action {
                    Button(action.0, action: action.1).buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(Brand.color)
                }
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) { content() }
                .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        }
    }

    /// Closes the menu-bar panel (it is the key window while it is open).
    private func close() {
        if let w = NSApp.keyWindow, w.className.contains("MenuBarExtra") || w is NSPanel { w.close() }
    }

    // MARK: Texts

    private var headline: String {
        switch controller.phase {
        case .recording: return "Ascult…"
        case .processing: return "Transcriu dictarea…"
        case .idle:
            if case .failed = engine.state { return "Modelul nu s-a putut încărca" }
            return engine.state == .ready ? "Gata de dictare" : "Se pregătește modelul…"
        }
    }

    private var dictationHint: String {
        var parts: [String] = []
        if let s = settings.dictationShortcut { parts.append(s.display) }
        if settings.pushToTalkKey != .off { parts.append("ține apăsat \(settings.pushToTalkKey.shortName)") }
        return parts.isEmpty ? "Textul se lipește în aplicația activă" : parts.joined(separator: " sau ")
    }

    private var engineText: String {
        switch engine.state {
        case .ready: return "încărcat"
        case .loading: return "se încarcă…"
        case .idle: return "se încarcă la prima folosire"
        case .failed(let m): return "eroare: \(m)"
        }
    }

    private var engineColor: Color {
        switch engine.state {
        case .ready: return .green
        case .loading: return .orange
        case .idle: return .gray
        case .failed: return .red
        }
    }

    private var cleanupTitle: String {
        guard settings.cleanupEnabled else { return "Curățare dezactivată" }
        guard settings.usesMLX else { return settings.ollamaModel + " (Ollama)" }
        return (settings.mlxModel.split(separator: "/").last.map(String.init) ?? settings.mlxModel)
            .replacingOccurrences(of: "-Instruct-4bit", with: "")
    }

    private var cleanupText: String {
        guard settings.cleanupEnabled else { return "textul rămâne cum l-a scris Whisper" }
        guard settings.usesMLX else { return "prin Ollama" }
        switch mlx.status {
        case .ready: return "pornit"
        case .starting: return "pornește…"
        case .stopped: return "oprit, pornește la prima dictare"
        case .notInstalled: return "mlx-lm nu este instalat"
        case .failed: return "indisponibil"
        }
    }

    private var cleanupColor: Color {
        guard settings.cleanupEnabled else { return .gray }
        guard settings.usesMLX else { return .green }
        return mlx.status.color
    }
}

// MARK: Building blocks

private struct MenuRow: View {
    let symbol: String
    let title: String
    let detail: String
    var trailing: String? = nil
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? AnyShapeStyle(Color.red) : AnyShapeStyle(Brand.gradient))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing).font(.caption.monospaced()).foregroundStyle(.tertiary)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowButtonStyle())
    }
}

private struct StatusRow: View {
    let color: Color
    var symbol: String? = nil
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let symbol { Image(systemName: symbol).foregroundStyle(.secondary) }
                else { Circle().fill(color).frame(width: 8, height: 8) }
            }
            .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct MenuDivider: View {
    var body: some View { Divider().padding(.leading, 48) }
}

/// Row highlight on hover/press, like a menu item.
private struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Highlight(configuration: configuration) }

    private struct Highlight: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(Color.primary.opacity(configuration.isPressed ? 0.1 : (hovering ? 0.05 : 0)))
                .onHover { hovering = $0 }
        }
    }
}

private struct FooterButton: View {
    let symbol: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
}
