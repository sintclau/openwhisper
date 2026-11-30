import Foundation

/// Records from the selected microphone into a WAV file in the recordings staging folder.
@MainActor
final class VoiceRecorder: ObservableObject {
    enum State: Equatable { case idle, recording, failed(String) }

    @Published private(set) var state: State = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0

    private let recorder = DictationAudioRecorder()
    private var startDate = Date()
    private var timer: Timer?

    static var directory: URL {
        let url = AppSettings.supportDirectory.appendingPathComponent("recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Asks for microphone permission if needed, then starts recording.
    func start() async {
        guard state != .recording else { return }
        switch DictationAudioRecorder.micStatus {
        case .authorized: break
        case .notDetermined:
            guard await DictationAudioRecorder.requestMicAccess() else {
                state = .failed("Acces la microfon refuzat. Activează-l în Setări Sistem."); return
            }
        default:
            state = .failed("Acces la microfon refuzat. Activează-l în Setări Sistem."); return
        }
        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async { self?.level = level }
        }
        do { try recorder.start() } catch {
            state = .failed("Eroare microfon: \(error.localizedDescription)"); return
        }
        startDate = Date()
        elapsed = 0
        state = .recording
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.elapsed = Date().timeIntervalSince(self.startDate)
            }
        }
    }

    /// Stops and writes the file; nil when nothing usable was captured.
    func stop() -> URL? {
        timer?.invalidate(); timer = nil
        let samples = recorder.stop()
        state = .idle
        level = 0
        guard samples.count > Int(DictationAudioRecorder.sampleRate / 2) else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy HH.mm.ss"
        let stamp = formatter.string(from: Date())
        let url = Self.directory.appendingPathComponent("Înregistrare \(stamp) \(UUID().uuidString.prefix(4)).wav")
        do {
            try TranscriptPipeline.writeWAV(samples, to: url)
            return url
        } catch {
            state = .failed("Nu am putut salva înregistrarea: \(error.localizedDescription)")
            return nil
        }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        recorder.stop()
        state = .idle
        level = 0
    }
}
