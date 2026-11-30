import FluidAudio
import Foundation
import WhisperKit
import struct WhisperKit.WordTiming // disambiguates from FluidAudio.WordTiming

/// Shared transcription engine: WhisperKit, or FluidAudio's Parakeet when that model is selected.
/// Loads the model once and serializes transcriptions.
actor TranscriptionEngine {
    static let shared = TranscriptionEngine()

    enum State: Equatable { case idle, loading, ready, failed(String) }

    private var whisperKit: WhisperKit?
    private var loadedModel: String?
    private var loadTask: Task<WhisperKit, Error>?
    private var parakeet: AsrManager?
    private var parakeetTask: Task<AsrManager, Error>?
    private(set) var state: State = .idle {
        didSet {
            let loaded = state == .ready ? loadedModel : nil
            Self.readyLock.withLock { Self.ready = state == .ready; Self.loaded = loaded }
        }
    }

    private static let readyLock = NSLock()
    nonisolated(unsafe) private static var ready = false
    nonisolated(unsafe) private static var loaded: String?
    /// Synchronous, thread-safe view of `state == .ready` for UI code that can't await the actor.
    nonisolated static var isReadySnapshot: Bool { readyLock.withLock { ready } }
    /// Id of the model currently in memory (nil when none is loaded).
    nonisolated static var loadedModelSnapshot: String? { readyLock.withLock { loaded } }

    /// Frees the loaded model; the next transcription loads it again.
    func unload() {
        guard state == .ready else { return }
        whisperKit = nil; loadTask = nil
        parakeet = nil; parakeetTask = nil
        loadedModel = nil
        state = .idle
    }

    /// Loads (downloading on first run) the configured model. Safe to call repeatedly.
    func prepare() async throws {
        if WhisperModels.isParakeet(AppSettings.shared.activeModel) { _ = try await parakeetManager() } else { _ = try await kit() }
    }

    /// Loads Parakeet v3 (downloads on first use into FluidAudio's default cache) and frees any Whisper model.
    private func parakeetManager() async throws -> AsrManager {
        let model = AppSettings.shared.activeModel
        if let parakeet, loadedModel == model { return parakeet }
        if let parakeetTask, loadedModel == model { return try await parakeetTask.value }

        whisperKit = nil; loadTask = nil
        loadedModel = model
        state = .loading
        let task = Task {
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            return AsrManager(config: .default, models: models)
        }
        parakeetTask = task
        do {
            let manager = try await task.value
            parakeet = manager
            state = .ready
            return manager
        } catch {
            parakeetTask = nil
            loadedModel = nil
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    private func kit() async throws -> WhisperKit {
        let model = AppSettings.shared.activeModel
        if let whisperKit, loadedModel == model { return whisperKit }
        if let loadTask, loadedModel == model { return try await loadTask.value }

        parakeet = nil; parakeetTask = nil
        loadedModel = model
        state = .loading
        let task = Task {
            let config = WhisperKitConfig(
                model: model,
                downloadBase: AppSettings.supportDirectory.appendingPathComponent("models"),
                verbose: false,
                logLevel: .error,
                prewarm: true,
                load: true,
                download: true
            )
            return try await WhisperKit(config)
        }
        loadTask = task
        do {
            let kit = try await task.value
            whisperKit = kit
            state = .ready
            return kit
        } catch {
            loadTask = nil
            loadedModel = nil
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Transcribes 16 kHz mono Float samples.
    /// - Parameters:
    ///   - prompt: extra context (e.g. vocabulary) to bias spelling of names and technical terms.
    ///   - wordTimestamps: needed for aligning text to diarization segments.
    ///   - task: `.translate` makes Whisper output English (ignored by Parakeet).
    ///   - selection: forced language, or detection limited to `selection.allowed` (nil = any language).
    /// Parakeet ignores `selection` and `prompt`: it detects the language itself.
    func transcribe(
        _ samples: [Float],
        selection: LanguageSelection = AppSettings.shared.dictationSelection,
        prompt: String? = nil,
        wordTimestamps: Bool = false,
        task: DecodingTask = AppSettings.Overrides.translate ? .translate : .transcribe
    ) async throws -> [TranscriptionSegment] {
        if WhisperModels.isParakeet(AppSettings.shared.activeModel) { return try await transcribeParakeet(samples) }
        let kit = try await kit()
        let language = selection.language
        var options = DecodingOptions(
            task: task,
            language: language,
            temperature: 0,
            usePrefillPrompt: language != nil,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            wordTimestamps: wordTimestamps,
            chunkingStrategy: .vad
        )
        // Prompt tokens are deliberately not passed: with WhisperKit 0.18 + large-v3/turbo any prompt makes
        // the decoder emit end-of-text right away (empty transcript). Vocabulary is applied by the cleanup LLM.
        _ = prompt
        // Free auto-detection on short/noisy clips drifts to random languages (es, ru, bg…), and the
        // language WhisperKit reports back isn't reliable. So: if the detector's top pick isn't allowed,
        // force the likeliest allowed language; if the output still contains non-Latin script, retry forced.
        var retryLanguage: String?
        if language == nil, let allowed = selection.allowed, !allowed.isEmpty {
            let probs = try await kit.detectLangauge(audioArray: samples).langProbs
            let best = allowed.max { (probs[$0] ?? 0) < (probs[$1] ?? 0) }
            if let top = probs.max(by: { $0.value < $1.value })?.key, !allowed.contains(top) {
                options.language = best
                options.usePrefillPrompt = true
                options.detectLanguage = false
            } else {
                retryLanguage = best
            }
        }
        var results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        if let retryLanguage, results.contains(where: { Self.hasNonLatinLetters($0.text) }) {
            options.language = retryLanguage
            options.usePrefillPrompt = true
            options.detectLanguage = false
            results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        }
        if ProcessInfo.processInfo.environment["OPENWHISPER_DEBUG"] != nil {
            for r in results { for s in r.segments {
                print(String(format: "     whisper[%@] %.1f-%.1f nsp=%.2f lp=%.2f cr=%.1f %@", r.language, s.start, s.end, s.noSpeechProb, s.avgLogprob, s.compressionRatio, s.text))
            } }
        }
        return results.flatMap(\.segments)
    }

    /// Runs Parakeet and maps its token timings onto WhisperKit segments (one per sentence) with word timings.
    private func transcribeParakeet(_ samples: [Float]) async throws -> [TranscriptionSegment] {
        let manager = try await parakeetManager()
        // The model needs at least one second of audio.
        let padded = samples.count < 16_000 ? samples + [Float](repeating: 0, count: 16_000 - samples.count) : samples
        var decoderState = TdtDecoderState.make()
        let result = try await manager.transcribe(padded, decoderState: &decoderState)
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            WordTiming(word: " " + $0.word, tokens: [], start: Float($0.startTime), end: Float($0.endTime), probability: 1)
        }
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        guard !words.isEmpty else {
            return [TranscriptionSegment(start: 0, end: Float(Double(samples.count) / 16_000), text: text)]
        }
        var segments: [TranscriptionSegment] = []
        var current: [WordTiming] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            segments.append(TranscriptionSegment(
                id: segments.count, start: first.start, end: last.end,
                text: current.map(\.word).joined().trimmingCharacters(in: .whitespaces), words: current))
            current = []
        }
        for w in words {
            current.append(w)
            if let c = w.word.last, ".?!…".contains(c) { flush() }
        }
        flush()
        return segments
    }

    private static func hasNonLatinLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x024F }
    }

    /// Convenience: plain text of a transcription.
    func transcribeText(_ samples: [Float], prompt: String? = nil) async throws -> String {
        let segments = try await transcribe(samples, prompt: prompt)
        return segments.map(\.text).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
