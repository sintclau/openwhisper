import AVFoundation
import Foundation

/// Playback for a transcript: the audio file via AVAudioPlayer, or the original video via AVPlayer
/// when one is attached. Play/pause, seek, rate and ~20 Hz time updates.
@MainActor
final class PlaybackController: ObservableObject {
    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var rate: Float = 1
    /// Set once the transcript's video is available; it then drives playback (and sound).
    @Published private(set) var video: AVPlayer?
    private(set) var duration: Double

    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    init(url: URL, fallbackDuration: Double) {
        let p = try? AVAudioPlayer(contentsOf: url)
        p?.enableRate = true
        p?.prepareToPlay()
        player = p
        duration = p?.duration ?? fallbackDuration
    }

    /// Switches playback to the video, keeping the current position.
    func attachVideo(_ item: AVPlayer, duration seconds: Double) {
        let t = currentTime, wasPlaying = isPlaying
        pause()
        player?.stop()
        video = item
        item.actionAtItemEnd = .pause
        if seconds.isFinite, seconds > 0 { duration = seconds }
        seek(to: t)
        if wasPlaying { play() }
    }

    func play() {
        if let video {
            if currentTime >= duration - 0.05 { seek(to: 0) }
            video.rate = rate
        } else if let player {
            if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
            player.enableRate = true
            player.rate = rate
            player.play()
        } else { return }
        isPlaying = true
        startTicker()
    }

    func pause() {
        video?.pause()
        player?.pause()
        isPlaying = false
        sync()
    }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to time: Double) {
        let t = min(max(0, time), duration)
        if let video {
            video.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = t
        } else if let player {
            player.currentTime = t
            sync()
        }
    }

    func setRate(_ value: Float) {
        rate = value
        player?.rate = value
        if isPlaying { video?.rate = value }
    }

    /// Stops playback and rewinds.
    func reset() {
        ticker?.cancel()
        player?.stop()
        player?.currentTime = 0
        video?.pause()
        video?.seek(to: .zero)
        isPlaying = false
        currentTime = 0
    }

    private func sync() {
        if let video {
            let t = video.currentTime().seconds
            if t.isFinite { currentTime = t }
        } else {
            currentTime = player?.currentTime ?? 0
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.sync()
                if self.video != nil {
                    if self.currentTime >= self.duration - 0.05 { self.pause(); return }
                } else if self.player?.isPlaying != true {
                    self.isPlaying = false
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }
}
