import Combine
import Foundation

enum LabelScope { case paragraph, cluster }

/// State and actions for one open transcript: editing, labeling, playback.
@MainActor
final class TranscriptViewModel: ObservableObject {
    @Published var transcript: Transcript
    @Published private(set) var isPlaying = false
    @Published private(set) var activeId: UUID?
    /// Show the translated text in paragraph rows (and use it in exports).
    @Published var showTranslation = false
    /// AI actions (summary, chat, prompts, translation) for this transcript.
    lazy var ai = AIViewModel(self)
    /// Set when the transcript is moved to the trash: nothing may be written back to disk.
    var isDeleted = false

    let playback: PlaybackController
    private var cancellables: Set<AnyCancellable> = []
    private var saveTask: Task<Void, Never>?
    private let store = SpeakerStore.shared

    init(_ transcript: Transcript) {
        self.transcript = transcript
        playback = PlaybackController(url: TranscriptStorage.audioURL(for: transcript.id), fallbackDuration: transcript.duration)
        playback.$isPlaying.sink { [weak self] in
            if self?.isPlaying != $0 { self?.isPlaying = $0 }
        }.store(in: &cancellables)
        playback.$currentTime.sink { [weak self] in self?.updateActive($0) }.store(in: &cancellables)
        if transcript.sourceMediaPath != nil || transcript.sourceMediaBookmark != nil {
            let snapshot = transcript
            Task { [weak self] in
                if let v = await VideoSource.player(for: snapshot) { self?.playback.attachVideo(v.player, duration: v.duration) }
            }
        }
    }

    // MARK: Editing

    func setText(_ id: UUID, _ text: String) {
        guard let i = index(id), transcript.paragraphs[i].text != text else { return }
        transcript.paragraphs[i].text = text
        scheduleSave()
    }

    /// Runs the find & replace rules over every paragraph; returns how many paragraphs changed.
    @discardableResult
    func applyReplacements() -> Int {
        var changed = 0
        for i in transcript.paragraphs.indices {
            let updated = TextReplacements.apply(transcript.paragraphs[i].text)
            if updated != transcript.paragraphs[i].text {
                transcript.paragraphs[i].text = updated
                changed += 1
            }
        }
        if changed > 0 { saveNow() }
        return changed
    }

    func rename(_ title: String) {
        transcript.title = title
        scheduleSave()
    }

    // MARK: Labeling

    /// Labels a paragraph (or its whole cluster) manually and teaches the speaker store.
    func assign(name: String, to id: UUID, scope: LabelScope) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = index(id) else { return }
        let cluster = transcript.paragraphs[i].clusterId
        var targets = [i]
        if scope == .cluster {
            targets = transcript.paragraphs.indices.filter {
                transcript.paragraphs[$0].clusterId == cluster && transcript.paragraphs[$0].labelSource == .auto
            }
            if !targets.contains(i) { targets.append(i) }
            transcript.clusterNames[cluster] = name
        }
        for t in targets {
            transcript.paragraphs[t].speakerName = name
            transcript.paragraphs[t].labelSource = .manual
        }

        var samples: [[Float]] = []
        if scope == .cluster {
            let ps = targets.map { transcript.paragraphs[$0] }.filter { $0.embedding != nil }
            if let mean = Vec.mean(ps.compactMap(\.embedding), weights: ps.map { Float($0.end - $0.start) })
                ?? transcript.clusterEmbeddings[cluster] { samples.append(mean) }
            samples += ps.sorted { ($0.end - $0.start) > ($1.end - $1.start) }.prefix(6).compactMap(\.embedding)
        } else if let e = transcript.paragraphs[i].embedding {
            samples.append(e)
        }
        store.enroll(name: name, embeddings: samples)
        reidentify()
    }

    /// Removes a manual label, returning the paragraph to automatic identification.
    func clearLabel(_ id: UUID) {
        guard let i = index(id) else { return }
        transcript.paragraphs[i].labelSource = .auto
        transcript.paragraphs[i].speakerName = nil
        reidentify()
    }

    /// Re-matches every non-manual paragraph against the speaker store.
    func reidentify() {
        SpeakerMatcher.reidentify(&transcript, people: store.people,
                                  threshold: Float(AppSettings.shared.speakerMatchThreshold))
        save()
    }

    // MARK: Playback

    /// Plays from a paragraph's start, or pauses if that paragraph is already playing.
    func togglePlay(_ id: UUID) {
        guard let i = index(id) else { return }
        if isPlaying, activeId == id { playback.pause(); return }
        playback.seek(to: transcript.paragraphs[i].start)
        activeId = id
        playback.play()
    }

    func pause() { playback.pause() }

    func stop() {
        playback.reset()
        activeId = nil
        saveNow()
    }

    private func updateActive(_ t: Double) {
        guard isPlaying || t > 0 else { return }
        let id = transcript.paragraphs.last(where: { $0.start <= t + 0.05 })?.id ?? transcript.paragraphs.first?.id
        if activeId != id { activeId = id }
    }

    // MARK: Persistence

    func index(_ id: UUID) -> Int? { transcript.paragraphs.firstIndex { $0.id == id } }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func save() { saveNow() }

    func saveNow() {
        saveTask?.cancel()
        guard !isDeleted, TranscriptStorage.exists(transcript.id) else { return }
        try? TranscriptStorage.save(transcript)
        NotificationCenter.default.post(name: .transcriptSaved, object: transcript.id)
    }
}

extension Notification.Name {
    static let transcriptSaved = Notification.Name("vocea.transcriptSaved")
}
