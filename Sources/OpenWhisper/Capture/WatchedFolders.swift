import CoreServices
import Foundation
import SwiftUI

struct WatchedFolder: Codable, Identifiable, Hashable {
    var path: String
    var recursive = true
    var id: String { path }
}

/// Watches folders (FSEvents) and queues new audio/video files for transcription once their size has settled.
@MainActor
final class WatchedFolders: ObservableObject {
    static let shared = WatchedFolders()

    @Published private(set) var folders: [WatchedFolder] = []
    /// "none", "txt", "srt" or "md": exported next to the media file after transcription.
    @AppStorage("watchedExportFormat") var exportFormat = "none"

    private var processed: [String: Double] = [:]
    /// Paths handed to the import queue and not yet transcribed (prevents duplicate queueing).
    private var queued: Set<String> = []
    /// Files seen but not yet stable: path -> (size, mtime, first seen with these values).
    private var candidates: [String: (size: Int, mtime: Double, since: Date)] = [:]
    private var stream: FSEventStreamRef?
    private var scanWork: DispatchWorkItem?
    private var periodic: Timer?

    private static var storeURL: URL { AppSettings.supportDirectory.appendingPathComponent("watched-processed.json") }

    private init() {
        if let data = UserDefaults.standard.data(forKey: "watchedFolders"),
           let list = try? JSONDecoder().decode([WatchedFolder].self, from: data) { folders = list }
        if let data = try? Data(contentsOf: Self.storeURL),
           let map = try? JSONDecoder().decode([String: Double].self, from: data) { processed = map }
    }

    /// Starts watching at launch; picks up files that arrived while the app was closed.
    func start() {
        restartStream()
        periodic = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in WatchedFolders.shared.scan() }
        }
        scan()
    }

    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard !folders.contains(where: { $0.path == path }) else { return }
        let folder = WatchedFolder(path: path)
        baseline(folder)
        folders.append(folder)
        changed()
    }

    func remove(_ folder: WatchedFolder) {
        folders.removeAll { $0.path == folder.path }
        changed()
    }

    func setRecursive(_ on: Bool, for folder: WatchedFolder) {
        guard let i = folders.firstIndex(where: { $0.path == folder.path }) else { return }
        folders[i].recursive = on
        if on { baseline(folders[i]) }
        changed()
    }

    // MARK: Scanning

    /// Existing files are not "new": remember them without transcribing.
    private func baseline(_ folder: WatchedFolder) {
        for file in MediaFiles.files(in: URL(fileURLWithPath: folder.path), recursive: folder.recursive) {
            if let (_, mtime) = Self.attributes(file) { processed[file.path] = mtime }
        }
        saveProcessed()
    }

    private func changed() {
        if let data = try? JSONEncoder().encode(folders) { UserDefaults.standard.set(data, forKey: "watchedFolders") }
        restartStream()
        scan()
    }

    private func scheduleScan(after delay: Double = 1) {
        scanWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { WatchedFolders.shared.scan() } }
        scanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scan() {
        var unstable = false
        var ready: [(URL, Double)] = []
        for folder in folders {
            for file in MediaFiles.files(in: URL(fileURLWithPath: folder.path), recursive: folder.recursive) {
                guard !queued.contains(file.path), let (size, mtime) = Self.attributes(file), size > 0,
                      processed[file.path] != mtime else { continue }
                if let c = candidates[file.path], c.size == size, c.mtime == mtime {
                    if Date().timeIntervalSince(c.since) >= 2 { ready.append((file, mtime)) } else { unstable = true }
                } else {
                    candidates[file.path] = (size, mtime, Date())
                    unstable = true
                }
            }
        }
        for (file, mtime) in ready {
            candidates[file.path] = nil
            queued.insert(file.path)
            enqueue(file, mtime: mtime)
        }
        if unstable { scheduleScan(after: 1.5) }
    }

    private func enqueue(_ file: URL, mtime: Double) {
        let meta = ImportMeta(silent: true) { [weak self] transcript in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Only a finished transcription counts as processed; failures stay queued until the app restarts.
                self.processed[file.path] = mtime
                self.queued.remove(file.path)
                self.saveProcessed()
                self.export(transcript, next: file)
            }
        }
        TranscriptLibrary.shared.importFiles([file], meta: meta)
    }

    private func export(_ transcript: Transcript, next file: URL) {
        guard let format = ExportFormat(rawValue: exportFormat == "md" ? "markdown" : exportFormat) else { return }
        let base = file.deletingPathExtension()
        var dest = base.appendingPathExtension(format.fileExtension)
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = URL(fileURLWithPath: base.path + " (\(n))").appendingPathExtension(format.fileExtension)
            n += 1
        }
        var options = ExportOptions.saved
        options.format = format
        options.onlyFavorites = false
        options.useTranslation = false
        TranscriptExporter.write(transcript, options: options, to: dest)
    }

    private func saveProcessed() {
        if let data = try? JSONEncoder().encode(processed) { try? data.write(to: Self.storeURL, options: .atomic) }
    }

    private static func attributes(_ url: URL) -> (Int, Double)? {
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize, let date = v.contentModificationDate else { return nil }
        return (size, date.timeIntervalSince1970)
    }

    // MARK: FSEvents

    private func restartStream() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        let paths = folders.map(\.path)
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { WatchedFolders.shared.scheduleScan() } }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        guard let s = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }
}
