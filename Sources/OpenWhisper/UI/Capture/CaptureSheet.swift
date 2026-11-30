import SwiftUI

/// Records app audio ("Audio din aplicații") or a meeting (mic + app/system audio); Stop imports it.
struct CaptureSheet: View {
    let mode: CaptureMode
    @ObservedObject private var library = TranscriptLibrary.shared
    @ObservedObject private var coordinator = CaptureCoordinator.shared
    @StateObject private var recorder = CaptureRecorder()
    @State private var source: SystemAudioSource? = .all
    @Environment(\.dismiss) private var dismiss

    private var isMeeting: Bool { mode == .meeting }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: isMeeting ? "person.2.wave.2.fill" : "waveform.badge.mic")
                .font(.system(size: 28))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(recorder.state == .recording ? AnyShapeStyle(Color.red.gradient) : AnyShapeStyle(Brand.gradient), in: Circle())
            Text(isMeeting ? "Înregistrare ședință" : "Audio din aplicații").font(.title3.weight(.semibold))

            switch recorder.state {
            case .failed(let message, let permission):
                Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                if permission {
                    Text("Permite OpenWhisper în Setări Sistem › Confidențialitate › Înregistrare ecran și audio, apoi repornește aplicația.")
                        .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("Deschide Setări Sistem") { ScreenCapturePermission.openSettings() }
                }
                HStack {
                    Button("Închide") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Încearcă din nou") { Task { await recorder.cancel(); await recorder.loadApps() } }
                        .buttonStyle(.glassProminent)
                }
            case .recording:
                Text(TimeFormat.short(recorder.elapsed))
                    .font(.system(size: 40, weight: .light, design: .rounded)).monospacedDigit()
                LevelMeter(level: recorder.level).frame(height: 8)
                Text(sourceLabel).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack {
                    Button("Anulează") { Task { await recorder.cancel(); dismiss() } }.keyboardShortcut(.cancelAction)
                    Button { stopAndImport() } label: { Label("Oprește și transcrie", systemImage: "stop.fill") }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                }
            case .idle, .starting:
                picker
                if isMeeting {
                    Label(MicName.current, systemImage: "mic.fill").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Anulează") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button { start() } label: { Label("Începe înregistrarea", systemImage: "record.circle") }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                        .disabled(recorder.state == .starting || source == nil)
                }
            }
        }
        .padding(26)
        .frame(width: 400)
        .task {
            await recorder.loadApps()
            if isMeeting, coordinator.consumeStartPending() { start() }
        }
        .onChange(of: coordinator.meetingToggle) {
            guard isMeeting else { return }
            switch recorder.state {
            case .recording: stopAndImport()
            case .idle: start()
            default: break
            }
        }
        .onDisappear { Task { await recorder.cancel() } }
    }

    private var picker: some View {
        List(selection: $source) {
            Label("Tot sunetul sistemului", systemImage: "speaker.wave.3.fill").tag(SystemAudioSource?.some(.all))
            ForEach(recorder.apps) { app in
                Label {
                    Text(app.name)
                } icon: {
                    if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                    else { Image(systemName: "app") }
                }
                .tag(SystemAudioSource?.some(.app(app.bundleID)))
            }
        }
        .listStyle(.bordered)
        .frame(height: 210)
    }

    private var sourceLabel: String {
        let system: String
        switch source {
        case .app(let id): system = recorder.apps.first { $0.bundleID == id }?.name ?? "aplicație"
        default: system = "tot sunetul sistemului"
        }
        return isMeeting ? "Microfon + \(system)" : system.prefix(1).uppercased() + system.dropFirst()
    }

    private func start() {
        guard let source else { return }
        Task { await recorder.start(mode: mode, source: source) }
    }

    private func stopAndImport() {
        Task {
            if let r = await recorder.stop() {
                library.importRecording(r.url, meta: ImportMeta(title: r.title, kind: isMeeting ? .meeting : .recording))
                dismiss()
            }
        }
    }
}

private enum MicName {
    static var current: String {
        let uid = AppSettings.shared.inputDeviceUID
        if let d = AudioDevices.inputDevices().first(where: { $0.uid == uid }) { return d.name }
        return AudioDevices.defaultInputName() ?? "Microfon implicit"
    }
}
