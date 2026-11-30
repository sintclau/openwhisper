import AVFoundation
import Foundation

/// Keeps a reference to the original video behind a transcript so it can be played inline.
enum VideoSource {
    static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "avi", "wmv", "flv", "mpg", "mpeg", "3gp", "mts", "m2ts", "ogv", "webm"]

    /// Records the file as the transcript's video when it is a video that stays on disk.
    static func attach(to t: inout Transcript, from url: URL, isTemporary: Bool) {
        guard !isTemporary, videoExtensions.contains(url.pathExtension.lowercased()) else { return }
        t.sourceMediaPath = url.path
        t.sourceMediaBookmark = try? url.bookmarkData()
    }

    /// The original video if it still exists (follows the bookmark when the file moved).
    static func resolve(_ t: Transcript) -> URL? {
        if let path = t.sourceMediaPath, FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        guard let data = t.sourceMediaBookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// An AVPlayer for the transcript's video, or nil when there is none or AVFoundation cannot play it.
    static func player(for t: Transcript) async -> (player: AVPlayer, duration: Double)? {
        guard let url = resolve(t) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let playable = try? await asset.load(.isPlayable), playable,
              let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return nil }
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        return (AVPlayer(playerItem: AVPlayerItem(asset: asset)), duration)
    }
}
