import SwiftUI

/// Floating capsule with play/pause, scrubber, time and speed.
struct PlaybackBar: View {
    @ObservedObject var playback: PlaybackController
    @State private var scrubbing: Double?

    var body: some View {
        HStack(spacing: 12) {
            Button { playback.toggle() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .buttonStyle(.borderless)
            .controlSize(.large)
            .help(playback.isPlaying ? "Pauză" : "Redă")

            Slider(value: Binding(get: { scrubbing ?? playback.currentTime }, set: { scrubbing = $0 }),
                   in: 0...max(playback.duration, 0.1)) { editing in
                if !editing, let t = scrubbing { playback.seek(to: t); scrubbing = nil }
            }
            .controlSize(.small)

            Text("\(TimeFormat.short(scrubbing ?? playback.currentTime)) / \(TimeFormat.short(playback.duration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)

            Menu {
                Picker("Viteză", selection: Binding(get: { playback.rate }, set: { playback.setRate($0) })) {
                    ForEach(PlaybackController.rates, id: \.self) { Text(Self.label($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(Self.label(playback.rate)).font(.callout.monospacedDigit())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Viteză de redare")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: 640)
        .padding(.horizontal, 24).padding(.bottom, 14).padding(.top, 6)
    }

    private static func label(_ rate: Float) -> String { String(format: "%g×", rate) }
}
