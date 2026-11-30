import Foundation
import UniformTypeIdentifiers

/// Extra info attached to a queued import: title override, origin and completion hooks.
struct ImportMeta {
    var title: String?
    var kind: TranscriptKind = .file
    var sourceURL: String?
    /// Don't jump to the transcript when done (background imports such as watched folders).
    var silent = false
    var onDone: ((Transcript) -> Void)?
}

/// Which files count as media, and folder expansion for batch imports.
enum MediaFiles {
    static let extensions: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "caf", "flac", "ogg", "oga", "opus", "wma", "amr", "webm", "weba", "mka",
        "mp4", "m4v", "mov", "mkv", "avi", "wmv", "flv", "mpg", "mpeg", "3gp", "ts", "mts", "m2ts", "ogv",
    ]

    static var contentTypes: [UTType] {
        [.audio, .movie, .audiovisualContent] + extensions.compactMap { UTType(filenameExtension: $0) }
    }

    static func isMedia(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// Replaces directories by the media files inside (recursively, sorted by path); other URLs pass through.
    static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return [url] }
            return files(in: url, recursive: true)
        }
    }

    static func files(in folder: URL, recursive: Bool) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = recursive
            ? [.skipsHiddenFiles, .skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: options)
        else { return [] }
        return (e.compactMap { $0 as? URL }).filter { isMedia($0) }.sorted { $0.path < $1.path }
    }
}

/// Locates command-line helpers; GUI apps don't inherit the shell PATH.
enum ExternalTools {
    static func find(_ name: String) -> URL? {
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for d in dirs {
            let path = d + "/" + name
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    /// Environment with Homebrew paths so yt-dlp can find ffmpeg.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        return env
    }

    static func staging(_ name: String) -> URL {
        let url = AppSettings.supportDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Decodes formats AVFoundation can't read (ogg, opus, webm, flac…) through ffmpeg to 16 kHz mono Float.
enum FFmpegDecoder {
    static func decode(_ url: URL) async throws -> [Float] {
        guard let ffmpeg = ExternalTools.find("ffmpeg") else { throw FFmpegError.missing }
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = ["-nostdin", "-v", "error", "-i", url.path, "-vn", "-ac", "1", "-ar", "16000", "-f", "f32le", "-"]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let errors = LockedString()
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { errors.append(String(decoding: d, as: UTF8.self)) }
        }
        let cancelled = LockedFlag()
        return try await withTaskCancellationHandler {
            try await Task.detached {
                try process.run()
                if cancelled.isSet { process.terminate() }
                // Stream stdout into the sample array instead of buffering the whole PCM stream as Data.
                var samples: [Float] = []
                samples.reserveCapacity(16_000 * 600)
                var carry = Data()
                let handle = out.fileHandleForReading
                while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    carry.append(chunk)
                    let n = carry.count / 4
                    guard n > 0 else { continue }
                    let old = samples.count
                    samples.append(contentsOf: repeatElement(0, count: n))
                    samples.withUnsafeMutableBytes { dst in
                        _ = carry.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: dst[old * 4 ..< (old + n) * 4]), count: n * 4)
                    }
                    carry = Data(carry.suffix(carry.count - n * 4))
                }
                process.waitUntilExit()
                try Task.checkCancellation()
                guard process.terminationStatus == 0 else {
                    let tail = errors.value.split(separator: "\n").suffix(3).joined(separator: " | ")
                    NSLog("ffmpeg exited with status %d: %@", process.terminationStatus, tail)
                    throw FFmpegError.failed
                }
                return samples
            }.value
        } onCancel: {
            cancelled.set()
            if process.isRunning { process.terminate() }
        }
    }

    enum FFmpegError: LocalizedError {
        case missing, failed
        var errorDescription: String? {
            switch self {
            case .missing: return "Format nesuportat. Instalează ffmpeg (brew install ffmpeg) pentru ogg/opus/webm/flac."
            case .failed: return "ffmpeg nu a putut decoda fișierul."
            }
        }
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.withLock { flag = true } }
    var isSet: Bool { lock.withLock { flag } }
}
