import AVKit
import SwiftUI

/// AVPlayerView without its own controls: the app's playback bar drives it.
struct VideoPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.showsFullScreenToggleButton = false
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Collapsible inline video with the current paragraph as a subtitle.
struct TranscriptVideoPanel: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject var playback: PlaybackController
    @AppStorage("videoCollapsed") private var collapsed = false

    private var subtitle: String? {
        guard let id = vm.activeId, let p = vm.transcript.paragraphs.first(where: { $0.id == id }) else { return nil }
        let text = vm.showTranslation ? (vm.transcript.translation?.texts[id.uuidString] ?? p.text) : p.text
        return text.isEmpty ? nil : text
    }

    var body: some View {
        if let player = playback.video {
            VStack(spacing: 0) {
                Button { withAnimation(.easeInOut(duration: 0.2)) { collapsed.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").rotationEffect(.degrees(collapsed ? 0 : 90)).font(.caption.weight(.semibold))
                        Label("Video", systemImage: "video").font(.callout.weight(.medium))
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !collapsed {
                    ZStack(alignment: .bottom) {
                        Color.black
                        VideoPlayerView(player: player)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .padding(.horizontal, 24).padding(.bottom, 14)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
                Divider()
            }
        }
    }
}
