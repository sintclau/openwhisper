import AppKit
import AVFoundation
import SwiftUI

/// Orchestrates a dictation: record -> transcribe -> clean -> paste.
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    enum Phase { case idle, recording, processing }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var history: [DictationEntry] = DictationHistoryStore.load()

    private let recorder = DictationAudioRecorder()
    private let hotkeys = DictationHotkeys()
    private let overlay = DictationOverlay()
    private let livePreview = DictationLivePreview()
    private var started = false
    private var recordingStart = Date()
    private var pushToTalk = false
    /// Frontmost app when the recording started; selects the dictation prompt.
    private var targetBundleId: String?

    private let minHold: TimeInterval = 0.3
    private let minSamples = Int(0.4 * DictationAudioRecorder.sampleRate)

    func start() {
        guard !started else { return }
        started = true
        hotkeys.isRecording = { [weak self] in self?.phase == .recording }
        hotkeys.onPushStart = { [weak self] in self?.beginRecording(pushToTalk: true) }
        hotkeys.onPushEnd = { [weak self] in if self?.pushToTalk == true { self?.finishRecording() } }
        hotkeys.onCancel = { [weak self] in self?.cancelRecording() }
        hotkeys.install()
        recorder.onLevel = { [overlay] level in
            DispatchQueue.main.async { overlay.model.push(level: level) }
        }
        DictationTextCleaner.shared.warmUp()
    }

    /// Menu / toggle hotkey action.
    func toggle() {
        switch phase {
        case .idle: beginRecording(pushToTalk: false)
        case .recording: finishRecording()
        case .processing: break
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Recording

    private func beginRecording(pushToTalk: Bool) {
        guard phase == .idle else { return }
        switch DictationAudioRecorder.micStatus {
        case .authorized: break
        case .notDetermined:
            Task {
                let ok = await DictationAudioRecorder.requestMicAccess()
                overlay.flash(ok ? "Microfon permis — încearcă din nou" : "Acces la microfon refuzat", ok: ok, seconds: 2.5)
            }
            return
        default:
            overlay.flash("Activează accesul la microfon în Setări Sistem", ok: false, seconds: 3)
            return
        }
        // While the model is still downloading/loading, a dictation would sit in "processing" for minutes.
        guard TranscriptionEngine.isReadySnapshot else {
            Task { try? await TranscriptionEngine.shared.prepare() }
            overlay.flash("Modelul se descarcă sau se încarcă — încearcă în câteva momente", ok: false, seconds: 2.5)
            return
        }
        do { try recorder.start() } catch {
            overlay.flash("Eroare microfon: \(error.localizedDescription)", ok: false, seconds: 3)
            return
        }
        self.pushToTalk = pushToTalk
        targetBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        recordingStart = Date()
        phase = .recording
        overlay.show(.listening)
        if AppSettings.shared.dictationLivePreview {
            livePreview.start(snapshot: { [recorder] in recorder.snapshot(lastSeconds: $0) }) { [overlay] text in
                overlay.model.preview = text
            }
        }
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        livePreview.stop()
        recorder.stop()
        phase = .idle
        overlay.hide()
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        livePreview.stop()
        let held = Date().timeIntervalSince(recordingStart)
        let samples = recorder.stop()
        if pushToTalk, held < minHold {
            phase = .idle
            overlay.hide()
            return
        }
        guard samples.count >= minSamples else {
            phase = .idle
            overlay.flash("Prea scurt", ok: false)
            return
        }
        phase = .processing
        overlay.show(.transcribing)
        Task { await process(samples) }
    }

    // MARK: Processing

    private func process(_ samples: [Float]) async {
        defer { phase = .idle }
        let settings = AppSettings.shared
        let prompt = settings.vocabularyTerms.joined(separator: ", ")
        let raw: String
        do {
            raw = try await TranscriptionEngine.shared.transcribeText(samples, prompt: prompt)
        } catch {
            overlay.flash("Eroare transcriere: \(error.localizedDescription)", ok: false, seconds: 3)
            return
        }
        guard !raw.isEmpty else {
            overlay.flash("Nu am auzit nimic", ok: false)
            return
        }

        var text = raw
        if settings.cleanupEnabled {
            overlay.show(.cleaning)
            text = await DictationTextCleaner.shared.clean(raw, style: DictationPromptStore.shared.style(forBundle: targetBundleId))
        }
        text = TextReplacements.apply(text)
        record(raw: raw, cleaned: text)

        switch DictationPaster.deliver(text) {
        case .pasted:
            overlay.flash("Lipit ✓", ok: true)
        case .copiedOnly:
            if settings.autoPaste {
                overlay.flash("Copiat în clipboard — activează Accesibilitate pentru lipire automată", ok: false, seconds: 3.5)
            } else {
                overlay.flash("Copiat în clipboard", ok: true)
            }
        }
    }

    private func record(raw: String, cleaned: String) {
        history.insert(DictationEntry(date: Date(), raw: raw, cleaned: cleaned), at: 0)
        if history.count > DictationHistoryStore.limit { history.removeLast(history.count - DictationHistoryStore.limit) }
        DictationHistoryStore.save(history)
    }
}
