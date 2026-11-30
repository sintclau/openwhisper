import AppKit
import Foundation

enum SidebarItem: Hashable {
    case home
    case queue
    case transcripts
    case favorites
    case folder(UUID)
    case dictations
    case meetings
    case trash
    case transcript(String)
    case person(UUID)
}

/// Progress of the file currently being processed.
@MainActor
final class ImportJob: ObservableObject {
    let name: String
    @Published var stage: PipelineStage = .converting
    @Published var fraction: Double?
    init(name: String) { self.name = name }
    func apply(_ p: PipelineProgress) { stage = p.stage; fraction = p.fraction }
}

/// An import that already ran (shown in "Coadă" until cleared).
struct FinishedJob: Identifiable {
    let id = UUID()
    let name: String
    let date: Date
    /// Transcript created by the job; nil when it failed or was cancelled.
    let transcriptID: String?
    let error: String?
    /// The queue entry of a failed job, so it can be run again.
    var retry: QueueItem?
}

/// One file waiting in (or running from) the import queue.
struct QueueItem: Identifiable {
    let id = UUID()
    let url: URL
    var meta: ImportMeta?
    /// A staging file made by the app (recording or download), not a user file.
    var isTemporary = false

    /// Downloads are worthless without their transcript; recordings are always kept.
    var isDownload: Bool { isTemporary && meta?.kind == .url }
}

/// All transcripts on disk plus the import queue.
@MainActor
final class TranscriptLibrary: ObservableObject {
    static let shared = TranscriptLibrary()

    @Published private(set) var items: [TranscriptInfo] = []
    @Published var selection: SidebarItem? = .home {
        didSet {
            if case .transcript(let id) = selection { noteOpened(id) }
            evictModels()
        }
    }
    @Published private(set) var trash: [TrashedTranscript] = []
    @Published private(set) var finished: [FinishedJob] = []
    /// Most recently opened transcript ids, newest first.
    @Published private(set) var recentlyOpened: [String] = UserDefaults.standard.stringArray(forKey: "recentlyOpened") ?? []
    @Published private(set) var job: ImportJob?
    /// 0 = automatic.
    @Published var speakerHint = 0
    @Published var errorMessage: String?
    @Published var showingRecorder = false
    @Published var showingBatchExport = false

    private var models: [String: TranscriptViewModel] = [:]
    /// Files waiting behind the one being processed.
    @Published private(set) var pending: [QueueItem] = []
    private var importTask: Task<Void, Never>?
    /// The pipeline run of the file being processed (cancelled on its own, the queue goes on).
    private var currentWork: Task<Transcript, Error>?

    private init() {
        items = TranscriptStorage.loadAll().map(TranscriptInfo.init).sorted { $0.date > $1.date }
        purgeExpiredTrash()
        trash = TranscriptStorage.loadTrash().sorted { $0.deletedAt > $1.deletedAt }
        NotificationCenter.default.addObserver(forName: .transcriptSaved, object: nil, queue: .main) { [weak self] note in
            guard let id = note.object as? String else { return }
            Task { @MainActor in self?.refresh(id) }
        }
    }

    func viewModel(for id: String) -> TranscriptViewModel? {
        if let vm = models[id] { return vm }
        guard let t = TranscriptStorage.load(id: id) else { return nil }
        let vm = TranscriptViewModel(t)
        models[id] = vm
        return vm
    }

    private func refresh(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }),
              let t = models[id]?.transcript ?? TranscriptStorage.load(id: id) else { return }
        items[i] = TranscriptInfo(t)
    }

    /// Drops cached view models (and their audio players) of transcripts that aren't open.
    private func evictModels() {
        var keep: Set<String> = []
        if case .transcript(let id) = selection { keep.insert(id) }
        for (id, vm) in models where !keep.contains(id) && !vm.ai.isBusy {
            vm.stop()
            models[id] = nil
        }
    }

    /// Current state of a transcript without creating a view model.
    func transcript(for id: String) -> Transcript? {
        models[id]?.transcript ?? TranscriptStorage.load(id: id)
    }

    /// Edits a transcript: through its view model when open, otherwise directly in its JSON file.
    func update(_ id: String, _ change: (inout Transcript) -> Void) {
        if let vm = models[id] {
            change(&vm.transcript)
            vm.save()
            return
        }
        guard var t = TranscriptStorage.load(id: id) else { return }
        change(&t)
        try? TranscriptStorage.save(t)
        if let i = items.firstIndex(where: { $0.id == id }) { items[i] = TranscriptInfo(t) }
    }

    // MARK: Import

    /// Queues files (folders are expanded recursively to their media files).
    func importFiles(_ urls: [URL], meta: ImportMeta? = nil) {
        let files = MediaFiles.expand(urls.filter(\.isFileURL))
        enqueue(files.map { QueueItem(url: $0, meta: meta) })
    }

    /// Imports a file made in the app (recording or download); it is removed once imported.
    func importRecording(_ url: URL, meta: ImportMeta? = nil) {
        enqueue([QueueItem(url: url, meta: meta, isTemporary: true)])
    }

    private func enqueue(_ items: [QueueItem]) {
        guard !items.isEmpty else { return }
        pending += items
        if importTask == nil { startQueue() }
    }

    private func startQueue() {
        importTask = Task {
            await processQueue()
            importTask = nil
            if !pending.isEmpty { startQueue() }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Importă fișier"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Alege fișiere audio/video sau foldere (se adaugă recursiv)."
        panel.allowedContentTypes = MediaFiles.contentTypes
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    /// Cancels the running file and everything waiting; imports queued afterwards still run.
    func cancelImport() {
        for item in pending { discard(item) }
        pending.removeAll()
        currentWork?.cancel()
    }

    /// Cleanup of a cancelled item: downloads are deleted, recordings are kept.
    private func discard(_ item: QueueItem) {
        if item.isDownload { try? FileManager.default.removeItem(at: item.url) }
    }

    /// Puts a failed import back in the queue with the same metadata.
    func retry(_ finishedID: UUID) {
        guard let job = finished.first(where: { $0.id == finishedID }), let item = job.retry else { return }
        finished.removeAll { $0.id == finishedID }
        enqueue([item])
    }

    private func processQueue() async {
        while !pending.isEmpty {
            let item = pending.removeFirst()
            let id = UUID().uuidString
            let meta = item.meta
            let job = ImportJob(name: meta?.title ?? item.url.deletingPathExtension().lastPathComponent)
            self.job = job
            let work = Task {
                try await TranscriptPipeline.run(
                    url: item.url, id: id, speakerHint: speakerHint,
                    vocabulary: AppSettings.shared.vocabularyTerms.joined(separator: ", "),
                    people: SpeakerStore.shared.people,
                    threshold: Float(AppSettings.shared.speakerMatchThreshold),
                    model: AppSettings.shared.whisperModel
                ) { p in Task { @MainActor in job.apply(p) } }
            }
            currentWork = work
            do {
                var transcript = try await work.value
                if let meta {
                    if let title = meta.title { transcript.title = title }
                    transcript.kind = meta.kind
                    transcript.sourceURL = meta.sourceURL
                }
                VideoSource.attach(to: &transcript, from: item.url, isTemporary: item.isTemporary)
                try TranscriptStorage.save(transcript)
                if item.isTemporary { try? FileManager.default.removeItem(at: item.url) }
                meta?.onDone?(transcript)
                items.insert(TranscriptInfo(transcript), at: 0)
                finished.insert(FinishedJob(name: job.name, date: Date(), transcriptID: id, error: nil), at: 0)
                if meta?.silent != true { selection = .transcript(id) }
            } catch {
                TranscriptStorage.delete(id: id)
                if error is CancellationError || work.isCancelled {
                    discard(item)
                } else {
                    errorMessage = "\(item.url.lastPathComponent): \(error.localizedDescription)"
                    finished.insert(FinishedJob(name: job.name, date: Date(), transcriptID: nil,
                                                error: error.localizedDescription, retry: item), at: 0)
                }
            }
            currentWork = nil
        }
        job = nil
    }

    // MARK: Manage

    /// Moves a transcript to "Șterse recent".
    func delete(_ id: String) {
        if let vm = models[id] {
            vm.isDeleted = true
            vm.ai.cancel()
            vm.stop()
        }
        models[id] = nil
        TranscriptStorage.moveToTrash(id: id)
        items.removeAll { $0.id == id }
        trash = TranscriptStorage.loadTrash().sorted { $0.deletedAt > $1.deletedAt }
        if selection == .transcript(id) { selection = .transcripts }
    }

    func restore(_ id: String) {
        TranscriptStorage.restore(id: id)
        trash.removeAll { $0.id == id }
        if let t = TranscriptStorage.load(id: id) {
            items.append(TranscriptInfo(t))
            items.sort { $0.date > $1.date }
        }
    }

    func deletePermanently(_ id: String) {
        TranscriptStorage.deleteFromTrash(id: id)
        trash.removeAll { $0.id == id }
    }

    func emptyTrash() {
        for t in trash { TranscriptStorage.deleteFromTrash(id: t.id) }
        trash.removeAll()
    }

    private func purgeExpiredTrash() {
        let cutoff = Date().addingTimeInterval(-Double(TranscriptStorage.trashRetentionDays) * 86_400)
        for t in TranscriptStorage.loadTrash() where t.deletedAt < cutoff {
            TranscriptStorage.deleteFromTrash(id: t.id)
        }
    }

    func clearFinished() {
        for job in finished { if let item = job.retry { discard(item) } }
        finished.removeAll()
    }

    private func noteOpened(_ id: String) {
        guard recentlyOpened.first != id else { return }
        recentlyOpened.removeAll { $0 == id }
        recentlyOpened.insert(id, at: 0)
        if recentlyOpened.count > 12 { recentlyOpened.removeLast(recentlyOpened.count - 12) }
        UserDefaults.standard.set(recentlyOpened, forKey: "recentlyOpened")
    }

    /// Recently opened transcripts that still exist.
    var openedItems: [TranscriptInfo] {
        recentlyOpened.compactMap { id in items.first { $0.id == id } }
    }

    /// Writes each transcript as Markdown into `folder`; returns how many files were written.
    @discardableResult
    func exportMarkdown(ids: Set<String>, to folder: URL) -> Int {
        var count = 0
        for item in items where ids.contains(item.id) {
            guard let transcript = transcript(for: item.id) else { continue }
            let base = item.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            var url = folder.appendingPathComponent(base).appendingPathExtension("md")
            var n = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = folder.appendingPathComponent("\(base) (\(n))").appendingPathExtension("md")
                n += 1
            }
            let text = "# \(item.title)\n\n" + TranscriptExporter.render(transcript, as: .markdown)
            if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil { count += 1 }
        }
        return count
    }

    func rename(_ id: String, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        update(id) { $0.title = title }
    }
}
