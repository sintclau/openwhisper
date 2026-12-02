import AppKit
import SwiftUI

/// Preferences of the live-caption panel.
final class CaptionSettings: ObservableObject {
    static let shared = CaptionSettings()
    /// "mic" or "system".
    @AppStorage("captionSource") var source = "mic"
    @AppStorage("captionFontSize") var fontSize = 28.0
    @AppStorage("captionBackgroundOpacity") var backgroundOpacity = 0.75
    @AppStorage("captionUppercase") var uppercase = false
    /// Show the still-changing last line immediately instead of waiting for it to settle.
    @AppStorage("captionInstant") var instant = true
    /// Language choice (see `Languages`), or `sameAsDictation`.
    @AppStorage("captionLanguage") var language = CaptionSettings.sameAsDictation
    static let sameAsDictation = "dictation"
    /// Target language (English name, as the LLM is prompted) for live translation; empty = off.
    @AppStorage("captionTranslateTo") var translateTo = ""
    /// With translation on, also show the original line above it.
    @AppStorage("captionShowOriginal") var showOriginal = true

    static let translationLanguages: [(label: String, model: String)] = [
        ("Română", "Romanian"), ("English", "English"), ("Deutsch", "German"), ("Français", "French"),
        ("Español", "Spanish"), ("Italiano", "Italian"), ("Magyar", "Hungarian"),
    ]
}

/// Rolling 16 kHz buffer holding the audio since the last committed caption.
private final class CaptionBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []

    func append(_ chunk: [Float]) { lock.withLock { samples += chunk } }
    func snapshot() -> [Float] { lock.withLock { samples } }
    func drop(_ n: Int) { lock.withLock { samples.removeFirst(min(n, samples.count)) } }
    func clear() { lock.withLock { samples.removeAll() } }
    func take() -> [Float] { lock.withLock { defer { samples = [] }; return samples } }
    /// Keeps only the last `n` samples.
    func keepLast(_ n: Int) { lock.withLock { if samples.count > n { samples.removeFirst(samples.count - n) } } }
}

/// Near-real-time captions: re-transcribes a rolling window about once a second and commits settled text.
@MainActor
final class LiveCaptionController: ObservableObject {
    static let shared = LiveCaptionController()

    @Published private(set) var isRunning = false
    @Published private(set) var committed: [String] = []
    @Published private(set) var partial = ""
    @Published private(set) var status: String?
    /// Translations of committed lines (keyed by the original text) when live translation is on.
    @Published private(set) var translations: [String: String] = [:]
    /// Last queued translation: lines are translated one after another, in order.
    private var translationChain: Task<Void, Never>?

    private let mic = MicCapture()
    private let system = SystemAudioCapture()
    private let buffer = CaptionBuffer()
    /// Whole session audio, offered for saving as a transcript when captions stop.
    private let session = CaptionBuffer()
    /// Every committed caption of the session (`committed` keeps only the last few).
    private var sessionText: [String] = []
    private var sessionStart = Date()
    private var loop: Task<Void, Never>?
    /// Bumped on every stop so a start() still awaiting permissions/stream setup knows it was cancelled.
    private var generation = 0
    private let panel = CaptionPanel()
    private static let rate = 16_000

    func toggle() {
        if isRunning { stop() } else { Task { await start() } }
    }

    func start() async {
        guard !isRunning else { return }
        isRunning = true
        generation += 1
        let myGeneration = generation
        committed = []; partial = ""; status = "Se pornește…"
        translations = [:]; translationChain = nil
        // The LLM server takes a few seconds to start: warm it up together with the audio.
        if !CaptionSettings.shared.translateTo.isEmpty { MLXServer.shared.ensureRunning(force: true) }
        buffer.clear(); session.clear(); sessionText = []; sessionStart = Date()
        panel.show(controller: self)
        do {
            if CaptionSettings.shared.source == "system" {
                system.onSamples = { [buffer, session] in buffer.append($0); session.append($0) }
                system.onStopped = { [weak self] _ in Task { @MainActor in self?.fail("Captarea sunetului de sistem s-a oprit.") } }
                try await system.start(.all)
            } else {
                guard await MicCapture.ensureAccess() else {
                    if generation == myGeneration { fail("Acces la microfon refuzat. Activează-l în Setări Sistem.") }
                    return
                }
                guard generation == myGeneration else { return }
                mic.onSamples = { [buffer, session] in buffer.append($0); session.append($0) }
                try mic.start()
            }
        } catch {
            guard generation == myGeneration else { return }
            fail((error as? CaptureError) == .permissionDenied
                 ? "Lipsește permisiunea Înregistrare ecran și audio (Setări Sistem › Confidențialitate)."
                 : "Eroare: \(error.localizedDescription)")
            return
        }
        // Stopped while the stream/mic was starting: tear down what we just started.
        guard isRunning, generation == myGeneration else {
            mic.stop()
            Task { await system.stop() }
            return
        }
        loop = Task { await run() }
    }

    func stop() {
        generation += 1
        loop?.cancel(); loop = nil
        mic.stop()
        Task { await system.stop() }
        isRunning = false
        panel.hide()
        offerSave()
    }

    private func fail(_ message: String) {
        generation += 1
        loop?.cancel(); loop = nil
        mic.stop()
        Task { await system.stop() }
        isRunning = false
        status = message
        offerSave()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if let self, !self.isRunning { self.panel.hide() }
        }
    }

    /// Asks whether to keep the session; yes = the audio goes through the normal import (speakers, word timings).
    private func offerSave() {
        let samples = session.take()
        let captions = sessionText
        sessionText = []
        let seconds = Double(samples.count) / Double(Self.rate)
        guard seconds >= 3, !captions.isEmpty || Self.rms(samples) > 0.003 else { return }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Salvezi subtitrarea ca transcriere?"
        alert.informativeText = "Sesiunea a durat \(TimeFormat.short(seconds)). Audio-ul se transcrie complet, cu separarea vorbitorilor, și apare în istoric."
        alert.addButton(withTitle: "Salvează")
        alert.addButton(withTitle: "Nu salva")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        let title = "Subtitrare live \(f.string(from: sessionStart))"
        let url = VoiceRecorder.directory.appendingPathComponent(
            "\(title.replacingOccurrences(of: ":", with: ".")) \(UUID().uuidString.prefix(4)).wav")
        let kind: TranscriptKind = CaptionSettings.shared.source == "system" ? .meeting : .recording
        Task.detached {
            do {
                try TranscriptPipeline.writeWAV(samples, to: url)
                await MainActor.run {
                    TranscriptLibrary.shared.importRecording(url, meta: ImportMeta(title: title, kind: kind))
                }
            } catch {
                await MainActor.run {
                    TranscriptLibrary.shared.errorMessage = "Nu am putut salva subtitrarea: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: Streaming loop

    private func run() async {
        status = "Se încarcă modelul…"
        do { try await TranscriptionEngine.shared.prepare() } catch {
            fail("Modelul nu s-a putut încărca: \(error.localizedDescription)"); return
        }
        status = nil
        let rate = Self.rate
        var quietTicks = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 800_000_000)
            let samples = buffer.snapshot()
            guard samples.count >= rate * 3 / 2 else { continue }

            // Silence: don't feed Whisper (it hallucinates), keep a short lead-in, clear old captions after a while.
            if Self.rms(samples.suffix(rate * 2)) < 0.003 {
                buffer.keepLast(rate)
                partial = ""
                quietTicks += 1
                if quietTicks > 8, !committed.isEmpty { committed = [] }
                continue
            }
            quietTicks = 0

            let segments: [TranscriptionSegmentLite]
            do { segments = try await Self.transcribe(samples, selection: AppSettings.shared.captionSelection) } catch { continue }
            guard !Task.isCancelled else { return }
            let text = Self.join(segments)
            let tailQuiet = Self.rms(samples.suffix(rate)) < 0.003
            let seconds = Double(samples.count) / Double(rate)

            if text.isEmpty {
                if seconds > 6 { buffer.keepLast(rate) }
                partial = ""
            } else if tailQuiet {
                commit(text); buffer.drop(samples.count)
            } else if seconds > 15 {
                commit(text); buffer.drop(samples.count)
            } else if seconds > 10, segments.count >= 2, let last = segments.last {
                commit(Self.join(segments.dropLast()))
                buffer.drop(Int(last.start * Double(rate)))
                partial = last.text
            } else {
                partial = text
            }
        }
    }

    private func commit(_ text: String) {
        guard !text.isEmpty else { return }
        committed.append(text)
        sessionText.append(text)
        translate(text)
        if committed.count > 3 { committed.removeFirst(committed.count - 3) }
        partial = ""
    }

    /// Queues a committed line for translation by the local LLM (no-op when translation is off).
    private func translate(_ text: String) {
        let target = CaptionSettings.shared.translateTo
        guard !target.isEmpty else { return }
        let previous = translationChain
        let myGeneration = generation
        translationChain = Task { [weak self] in
            await previous?.value
            let messages: [LLMMessage] = [
                .system("""
                You translate live captions into \(target). Reply with the translation only: no quotes, notes or explanations. \
                Keep names as they are. If the text is already in \(target), return it unchanged.
                """),
                .user(text),
            ]
            guard let result = try? await LLMClient.complete(messages, temperature: 0, maxTokens: 300),
                  !result.isEmpty else { return }
            await MainActor.run {
                guard let self, self.generation == myGeneration else { return }
                self.translations[text] = result
            }
        }
    }

    struct TranscriptionSegmentLite { var start: Double; var text: String }

    static func transcribe(_ samples: [Float], selection: LanguageSelection) async throws -> [TranscriptionSegmentLite] {
        let segs = try await TranscriptionEngine.shared.transcribe(samples, selection: selection)
        return segs.compactMap { s in
            let text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let bad = text.isEmpty || (s.noSpeechProb > 0.6 && s.avgLogprob < -1) || s.avgLogprob < -1.2 || s.compressionRatio > 2.6
            return bad ? nil : TranscriptionSegmentLite(start: Double(s.start), text: TextReplacements.apply(text))
        }
    }

    static func join<S: Sequence>(_ segs: S) -> String where S.Element == TranscriptionSegmentLite {
        segs.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func rms<S: Sequence>(_ s: S) -> Float where S.Element == Float {
        var sum: Float = 0, n: Float = 0
        for v in s { sum += v * v; n += 1 }
        return n > 0 ? (sum / n).squareRoot() : 0
    }
}

// MARK: Panel

private final class CaptionNSPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Floating, resizable, always-on-top caption window.
@MainActor
final class CaptionPanel {
    private var panel: NSPanel?

    func show(controller: LiveCaptionController) {
        let panel = self.panel ?? makePanel(controller)
        self.panel = panel
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    private func makePanel(_ controller: LiveCaptionController) -> NSPanel {
        let p = CaptionNSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 170),
                               styleMask: [.borderless, .resizable, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.minSize = NSSize(width: 320, height: 80)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: CaptionView(controller: controller))
        host.sizingOptions = []
        p.contentView = host
        if !p.setFrameUsingName("LiveCaptions"), let f = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: f.midX - 380, y: f.minY + 80))
        }
        p.setFrameAutosaveName("LiveCaptions")
        return p
    }
}

private struct CaptionView: View {
    @ObservedObject var controller: LiveCaptionController
    @ObservedObject private var settings = CaptionSettings.shared
    @State private var hovering = false

    private struct Line: Equatable {
        var text: String
        /// Small original shown above a translation.
        var original: String?
        /// Still settling, or waiting for its translation.
        var pending = false
    }

    private var translating: Bool { !settings.translateTo.isEmpty }

    private var lines: [Line] {
        // Translated lines take two rows when the original is shown, so keep fewer of them.
        let keep = translating && settings.showOriginal ? 2 : 3
        var out: [Line] = controller.committed.suffix(settings.instant && !controller.partial.isEmpty ? keep - 1 : keep).map { text in
            guard translating else { return Line(text: text) }
            if let t = controller.translations[text] { return Line(text: t, original: settings.showOriginal ? text : nil) }
            return Line(text: text, pending: true)
        }
        if settings.instant, !controller.partial.isEmpty { out.append(Line(text: controller.partial, pending: translating)) }
        return out.map { l in
            guard settings.uppercase else { return l }
            return Line(text: l.text.uppercased(), original: l.original?.uppercased(), pending: l.pending)
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                if let status = controller.status {
                    Text(status).foregroundStyle(.white.opacity(0.7))
                } else if lines.isEmpty {
                    Text("Ascult…").foregroundStyle(.white.opacity(0.4))
                } else {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        VStack(alignment: .leading, spacing: 2) {
                            if let original = line.original {
                                Text(original)
                                    .font(.system(size: max(12, settings.fontSize * 0.5), weight: .medium))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            // Untranslated text stays dimmed until its translation arrives.
                            Text(line.text).opacity(line.pending ? 0.55 : 1)
                        }
                        .opacity(i == lines.count - 1 ? 1 : 0.65)
                    }
                }
            }
            .font(.system(size: settings.fontSize, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.horizontal, 22).padding(.vertical, 16)
            .animation(.easeOut(duration: 0.15), value: lines)

            if hovering {
                Button { controller.stop() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain).padding(10).help("Închide subtitrarea live" + (AppSettings.shared.captionsShortcut.map { " (\($0.display))" } ?? ""))
            }
        }
        .glassEffect(.regular.tint(.black.opacity(settings.backgroundOpacity)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onHover { hovering = $0 }
    }
}
