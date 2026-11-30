import Foundation

/// Runs one AI job at a time for a transcript (summary, prompt, chat answer or translation) and persists the result.
@MainActor
final class AIViewModel: ObservableObject {
    enum Job: Equatable { case summary, prompt(UUID), chat, translation }

    @Published private(set) var job: Job?
    /// Live output of the running job (summary, prompt result or chat answer).
    @Published private(set) var streaming = ""
    @Published private(set) var status: String?
    @Published private(set) var progress: Double?
    @Published var error: String?

    private weak var vm: TranscriptViewModel?
    private var task: Task<Void, Never>?

    init(_ vm: TranscriptViewModel) { self.vm = vm }

    var isBusy: Bool { job != nil }

    func cancel() { task?.cancel() }

    private func launch(_ job: Job, _ work: @escaping () async throws -> Void) {
        guard self.job == nil else { return }
        self.job = job
        streaming = ""
        status = nil
        progress = nil
        error = nil
        task = Task {
            do { try await work() } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            self.job = nil
            self.status = nil
            self.progress = nil
            self.streaming = ""
            self.task = nil
        }
    }

    // MARK: Actions

    func summarize() {
        guard let t = vm?.transcript else { return }
        launch(.summary) {
            let text = try await TranscriptAI.summarize(t, status: { self.status = $0 }, partial: { self.streaming = $0 })
            guard let vm = self.vm else { return }
            vm.transcript.summary = text
            vm.save()
        }
    }

    func run(_ prompt: AIPrompt) {
        guard let t = vm?.transcript else { return }
        launch(.prompt(prompt.id)) {
            let text = try await TranscriptAI.run(prompt, on: t, status: { self.status = $0 }, partial: { self.streaming = $0 })
            guard let vm = self.vm else { return }
            vm.transcript.aiResults = [AIResult(title: prompt.name, text: text)] + (vm.transcript.aiResults ?? [])
            vm.save()
        }
    }

    func ask(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, job == nil, let vm else { return }
        let history = vm.transcript.chat ?? []
        vm.transcript.chat = history + [ChatMessage(role: "user", text: q)]
        vm.save()
        let t = vm.transcript
        launch(.chat) {
            let answer = try await TranscriptAI.chat(t, history: history, question: q, partial: { self.streaming = $0 })
            guard let vm = self.vm else { return }
            vm.transcript.chat = (vm.transcript.chat ?? []) + [ChatMessage(role: "assistant", text: answer)]
            vm.save()
        }
    }

    func translate(to language: String, modelName: String) {
        guard let t = vm?.transcript else { return }
        launch(.translation) {
            self.progress = 0
            let texts = try await TranscriptAI.translate(t, to: modelName, progress: { self.progress = $0 })
            guard let vm = self.vm else { return }
            vm.transcript.translation = TranscriptTranslation(language: language, texts: texts)
            vm.showTranslation = true
            vm.save()
        }
    }

    func clearChat() {
        vm?.transcript.chat = nil
        vm?.save()
    }

    func deleteResult(_ id: UUID) {
        vm?.transcript.aiResults?.removeAll { $0.id == id }
        vm?.save()
    }

    func deleteSummary() {
        vm?.transcript.summary = nil
        vm?.save()
    }

    func deleteTranslation() {
        vm?.transcript.translation = nil
        vm?.showTranslation = false
        vm?.save()
    }

    func seek(to seconds: Double) {
        vm?.playback.seek(to: seconds)
        vm?.playback.play()
    }
}

// MARK: - Filler words

extension TranscriptViewModel {
    var hasFillerBackup: Bool { transcript.paragraphs.contains { $0.originalText != nil } }

    /// Removes vocal hesitations from every paragraph (undoable); returns how many paragraphs changed.
    @discardableResult
    func removeFillers() -> Int {
        var changed = 0
        for i in transcript.paragraphs.indices {
            let text = transcript.paragraphs[i].text
            let stripped = FillerWords.strip(text)
            guard stripped != text, !stripped.isEmpty else { continue }
            if transcript.paragraphs[i].originalText == nil { transcript.paragraphs[i].originalText = text }
            transcript.paragraphs[i].text = stripped
            changed += 1
        }
        if changed > 0 { save() }
        return changed
    }

    func restoreFillers() {
        for i in transcript.paragraphs.indices {
            if let original = transcript.paragraphs[i].originalText {
                transcript.paragraphs[i].text = original
                transcript.paragraphs[i].originalText = nil
            }
        }
        save()
    }
}
