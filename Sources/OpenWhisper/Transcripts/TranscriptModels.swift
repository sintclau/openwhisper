import Accelerate
import Foundation
import SwiftUI

enum LabelSource: String, Codable { case auto, manual }

/// A run of consecutive words by one speaker.
struct Paragraph: Identifiable, Codable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String
    /// Speaker id assigned by the diarizer ("S1", "S2", …).
    var clusterId: String
    /// nil = unlabeled (shown as "Vorbitor N").
    var speakerName: String?
    var labelSource: LabelSource = .auto
    /// L2-normalized speaker embedding of this paragraph's audio, when long enough.
    var embedding: [Float]?
    /// Text before "Elimină cuvintele de umplutură" (nil = never cleaned); lets the action be undone.
    var originalText: String?
    /// Starred by the user (nil = not starred).
    var favorite: Bool?
    /// Whisper word timings, for highlighting during playback (nil in older transcripts).
    var words: [TimedWord]?

    var displayName: String { speakerName ?? Paragraph.clusterLabel(clusterId) }

    static func clusterLabel(_ clusterId: String) -> String {
        let digits = clusterId.filter(\.isNumber)
        return "Vorbitor \(digits.isEmpty ? clusterId : digits)"
    }
}

/// One recognized word with its time in the file (seconds).
struct TimedWord: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double

    private enum CodingKeys: String, CodingKey { case text = "w", start = "s", end = "e" }
}

struct Transcript: Identifiable, Codable {
    var id: String
    var title: String
    var date: Date
    var duration: Double
    var model: String
    var paragraphs: [Paragraph]
    /// Mean embedding per diarizer cluster (normalized).
    var clusterEmbeddings: [String: [Float]] = [:]
    /// Cluster-level names found by matching against known speakers.
    var clusterNames: [String: String] = [:]
    /// Where the transcript came from; nil (older files) = file.
    var kind: TranscriptKind?
    /// Original link for transcripts imported from a URL.
    var sourceURL: String?
    /// AI summary (Markdown), generated from the AI tab.
    var summary: String?
    /// Results of custom prompts, newest first.
    var aiResults: [AIResult]?
    /// "Chat cu transcrierea" history.
    var chat: [ChatMessage]?
    var translation: TranscriptTranslation?
    /// User folder this transcript lives in (nil = none).
    var folderId: UUID?
    /// Starred transcript.
    var isFavorite: Bool?
    /// Original video file (set at import when the source was a video) and a bookmark that survives moves.
    var sourceMediaPath: String?
    var sourceMediaBookmark: Data?
}

enum TranscriptKind: String, Codable { case file, recording, meeting, url }

/// Lightweight sidebar entry.
struct TranscriptInfo: Identifiable {
    var id: String
    var title: String
    var date: Date
    var duration: Double
    var searchText: String
    /// First ~300 characters of the transcript, for cards.
    var preview: String
    var kind: TranscriptKind
    var folderId: UUID?
    var isFavorite: Bool

    init(_ t: Transcript) {
        id = t.id; title = t.title; date = t.date; duration = t.duration; kind = t.kind ?? .file
        folderId = t.folderId; isFavorite = t.isFavorite ?? false
        let full = t.paragraphs.map(\.text).joined(separator: " ")
        searchText = full.lowercased()
        preview = String(full.prefix(300))
    }
}

/// A transcript sitting in "Șterse recent".
struct TrashedTranscript: Identifiable {
    var info: TranscriptInfo
    var deletedAt: Date
    var id: String { info.id }
}

enum TranscriptStorage {
    static var root: URL {
        let url = AppSettings.supportDirectory.appendingPathComponent("transcripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// Folder of a transcript; does not create it (see `createDirectory(for:)`).
    static func directory(for id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }
    /// Creates the folder for a transcript being imported.
    @discardableResult
    static func createDirectory(for id: String) -> URL {
        let url = directory(for: id)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func exists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: directory(for: id).path)
    }
    static func audioURL(for id: String) -> URL { directory(for: id).appendingPathComponent("audio.wav") }
    static func jsonURL(for id: String) -> URL { directory(for: id).appendingPathComponent("transcript.json") }

    /// Writes transcript.json; fails when the transcript folder doesn't exist (deleted transcripts stay deleted).
    static func save(_ t: Transcript) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(t).write(to: jsonURL(for: t.id), options: .atomic)
    }

    static func load(id: String) -> Transcript? {
        guard let data = try? Data(contentsOf: jsonURL(for: id)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(Transcript.self, from: data)
    }

    static func loadAll() -> [Transcript] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("transcript.json")) else { return nil }
            return try? dec.decode(Transcript.self, from: data)
        }
    }

    static func delete(id: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
    }

    // MARK: Trash

    static let trashRetentionDays = 30
    private static let trashMarker = "trashed-at"

    static var trashRoot: URL {
        let url = AppSettings.supportDirectory.appendingPathComponent("trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Moves a transcript folder into the trash and stamps the deletion time.
    static func moveToTrash(id: String) {
        let fm = FileManager.default
        let source = root.appendingPathComponent(id, isDirectory: true)
        let target = trashRoot.appendingPathComponent(id, isDirectory: true)
        try? fm.removeItem(at: target)
        guard (try? fm.moveItem(at: source, to: target)) != nil else { return }
        try? ISO8601DateFormatter().string(from: Date())
            .write(to: target.appendingPathComponent(trashMarker), atomically: true, encoding: .utf8)
    }

    static func restore(id: String) {
        let fm = FileManager.default
        let source = trashRoot.appendingPathComponent(id, isDirectory: true)
        let target = root.appendingPathComponent(id, isDirectory: true)
        try? fm.removeItem(at: source.appendingPathComponent(trashMarker))
        try? fm.removeItem(at: target)
        try? fm.moveItem(at: source, to: target)
    }

    static func deleteFromTrash(id: String) {
        try? FileManager.default.removeItem(at: trashRoot.appendingPathComponent(id, isDirectory: true))
    }

    static func loadTrash() -> [TrashedTranscript] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let dirs = (try? FileManager.default.contentsOfDirectory(at: trashRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("transcript.json")),
                  let t = try? dec.decode(Transcript.self, from: data) else { return nil }
            let stamp = (try? String(contentsOf: dir.appendingPathComponent(trashMarker), encoding: .utf8))
                .flatMap { ISO8601DateFormatter().date(from: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let modified = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return TrashedTranscript(info: TranscriptInfo(t), deletedAt: stamp ?? modified ?? Date())
        }
    }
}

/// Small vector helpers for embeddings.
enum Vec {
    static func normalized(_ v: [Float]) -> [Float] {
        var sumSq: Float = 0
        vDSP_svesq(v, 1, &sumSq, vDSP_Length(v.count))
        let n = sumSq.squareRoot()
        return n > 1e-9 ? v.map { $0 / n } : v
    }

    /// Dot product (= cosine for normalized vectors); -1 on dimension mismatch.
    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var r: Float = 0
        vDSP_dotpr(a, 1, b, 1, &r, vDSP_Length(a.count))
        return r
    }

    /// Weighted mean of vectors, re-normalized.
    static func mean(_ vectors: [[Float]], weights: [Float]? = nil) -> [Float]? {
        guard let first = vectors.first else { return nil }
        var acc = [Float](repeating: 0, count: first.count)
        for (i, v) in vectors.enumerated() where v.count == acc.count {
            let w = weights?[i] ?? 1
            for j in 0..<acc.count { acc[j] += v[j] * w }
        }
        return normalized(acc)
    }
}

enum TimeFormat {
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
    }
    /// mm:ss, or h:mm:ss for an hour or more.
    static func short(_ s: Double) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
                         : String(format: "%02d:%02d", t / 60, t % 60)
    }
    static func srt(_ s: Double) -> String {
        let ms = Int((max(0, s) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60000) % 60, (ms / 1000) % 60, ms % 1000)
    }
}

enum SpeakerPalette {
    private static var colors: [Color] { SpeakerPaletteChoice.current.colors }

    static func color(for p: Paragraph) -> Color {
        if let name = p.speakerName { return color(forName: name) }
        let n = Int(p.clusterId.filter(\.isNumber)) ?? 0
        return colors[n % colors.count]
    }

    static func color(forName key: String) -> Color {
        var h: UInt32 = 5381
        for u in key.lowercased().unicodeScalars { h = h &* 33 &+ u.value }
        return colors[Int(h % UInt32(colors.count))]
    }
}
