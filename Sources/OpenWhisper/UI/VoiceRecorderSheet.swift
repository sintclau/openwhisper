import SwiftUI

/// Records from the selected microphone; Stop imports the recording through the normal pipeline.
struct VoiceRecorderSheet: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @StateObject private var recorder = VoiceRecorder()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "mic.fill")
                .font(.system(size: 30))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(recorder.state == .recording ? AnyShapeStyle(Color.red.gradient) : AnyShapeStyle(Brand.gradient), in: Circle())

            if case .failed(let message) = recorder.state {
                Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Închide") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Text(TimeFormat.short(recorder.elapsed))
                    .font(.system(size: 40, weight: .light, design: .rounded)).monospacedDigit()
                LevelMeter(level: recorder.level).frame(height: 8)
                Text(MicName.current).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Anulează") { recorder.cancel(); dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button {
                        if let url = recorder.stop() { library.importRecording(url) }
                        if recorder.state == .idle { dismiss() }
                    } label: { Label("Oprește și transcrie", systemImage: "stop.fill") }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(recorder.state != .recording)
                }
            }
        }
        .padding(28)
        .frame(width: 340)
        .task { await recorder.start() }
        .onDisappear { if recorder.state == .recording { recorder.cancel() } }
    }
}

private enum MicName {
    static var current: String {
        let uid = AppSettings.shared.inputDeviceUID
        if let d = AudioDevices.inputDevices().first(where: { $0.uid == uid }) { return d.name }
        return AudioDevices.defaultInputName() ?? "Microfon implicit"
    }
}

struct LevelMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.cardFill)
                Capsule().fill(Brand.horizontal)
                    .frame(width: max(8, geo.size.width * CGFloat(level)))
                    .animation(.easeOut(duration: 0.1), value: level)
            }
        }
    }
}
