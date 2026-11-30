import Foundation

/// Downloads a media URL (direct file via URLSession, everything else via yt-dlp) and queues it for transcription.
@MainActor
final class URLImporter: ObservableObject {
    static let shared = URLImporter()

    @Published private(set) var isBusy = false
    @Published private(set) var status = ""
    @Published private(set) var fraction: Double?
    @Published var error: String?

    private var task: Task<Void, Never>?
    private var process: Process?

    func submit(_ text: String) {
        guard !isBusy else { return }
        error = nil
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var url = URL(string: raw)
        if url?.scheme == nil, raw.contains("."), !raw.contains(" ") { url = URL(string: "https://" + raw) }
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else {
            error = "Link invalid. Introdu un link YouTube sau un URL http(s) către un fișier audio/video."
            return
        }
        isBusy = true
        fraction = nil
        status = "Pregătesc descărcarea…"
        task = Task {
            do {
                let (file, title) = MediaFiles.isMedia(url) ? try await download(url) : try await ytdlp(url)
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: file)
                    throw CancellationError()
                }
                TranscriptLibrary.shared.importRecording(file, meta: ImportMeta(title: title, kind: .url, sourceURL: url.absoluteString))
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            isBusy = false
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
        if process?.isRunning == true { process?.terminate() }
    }

    // MARK: Direct files

    private func download(_ url: URL) async throws -> (URL, String) {
        status = "Descarc fișierul…"
        let downloader = FileDownloader { [weak self] f in Task { @MainActor in self?.fraction = f; self?.status = "Descarc fișierul… \(Int((f ?? 0) * 100))%" } }
        let tmp = try await withTaskCancellationHandler { try await downloader.download(url) } onCancel: { downloader.cancel() }
        let name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        let dest = ExternalTools.staging("downloads").appendingPathComponent(UUID().uuidString + "-" + name)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return (dest, (name as NSString).deletingPathExtension)
    }

    // MARK: yt-dlp

    private func ytdlp(_ url: URL) async throws -> (URL, String) {
        guard let binary = ExternalTools.find("yt-dlp") else { throw URLImportError.missingYtDlp }
        status = "Descarc audio (yt-dlp)…"
        let dir = ExternalTools.staging("downloads")
        let p = Process()
        p.executableURL = binary
        p.environment = ExternalTools.environment
        p.arguments = ["--no-playlist", "-x", "--audio-format", "m4a", "--newline", "--progress", "--no-warnings",
                       "-o", dir.path.replacingOccurrences(of: "%", with: "%%") + "/\(UUID().uuidString)-%(id)s.%(ext)s", "--print", "after_move:OWRESULT\t%(title)s\t%(filepath)s", url.absoluteString]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let errors = LockedString()
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { errors.append(String(decoding: d, as: UTF8.self)) }
        }
        process = p
        try p.run()
        if Task.isCancelled { p.terminate() }

        var result: (URL, String)?
        for try await line in out.fileHandleForReading.bytes.lines {
            if line.hasPrefix("OWRESULT\t") {
                let parts = line.components(separatedBy: "\t")
                if parts.count >= 3 { result = (URL(fileURLWithPath: parts[2]), parts[1]) }
            } else if let pct = Self.percent(line) {
                fraction = pct / 100
                status = "Descarc audio… \(Int(pct))%"
            } else if line.contains("[ExtractAudio]") || line.contains("[Merger]") {
                status = "Convertesc audio…"
                fraction = nil
            }
        }
        p.waitUntilExit()
        process = nil
        if Task.isCancelled {
            if let result { try? FileManager.default.removeItem(at: result.0) }
            throw CancellationError()
        }
        guard p.terminationStatus == 0, let result else {
            let tail = errors.value.split(separator: "\n").last.map(String.init) ?? "yt-dlp a eșuat."
            throw URLImportError.failed(tail)
        }
        return result
    }

    private static func percent(_ line: String) -> Double? {
        guard line.hasPrefix("[download]"), let r = line.range(of: "%") else { return nil }
        let head = line[..<r.lowerBound].split(separator: " ").last
        return head.flatMap { Double($0) }
    }

    enum URLImportError: LocalizedError {
        case missingYtDlp, failed(String)
        var errorDescription: String? {
            switch self {
            case .missingYtDlp: return "Instalează yt-dlp: brew install yt-dlp"
            case .failed(let m): return "Descărcarea a eșuat: \(m)"
            }
        }
    }
}

final class LockedString: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ s: String) { lock.withLock { text += s } }
    var value: String { lock.withLock { text } }
}

/// One-shot URLSession download with progress.
private final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: (Double?) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    /// Set by `cancel()`; checked when the URLSession task is created, so an early cancel isn't lost.
    private var cancelled = false

    init(onProgress: @escaping (Double?) -> Void) { self.onProgress = onProgress }

    func download(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            continuation = cont
            if cancelled {
                lock.unlock()
                finish(.failure(CancellationError()))
                return
            }
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session = s
            let t = s.downloadTask(with: url)
            task = t
            lock.unlock()
            t.resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let t = task
        lock.unlock()
        t?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system deletes `location` on return, so move it first.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: location, to: keep)
            finish(.success(keep))
        } catch { finish(.failure(error)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        let s = session
        lock.unlock()
        guard let c else { return }
        s?.finishTasksAndInvalidate()
        c.resume(with: result)
    }
}
