import Foundation

enum CaptureMode: String, Identifiable {
    case appAudio, meeting
    var id: String { rawValue }
}

/// Opens the capture sheets from anywhere (Home tiles, menu bar).
@MainActor
final class CaptureCoordinator: ObservableObject {
    static let shared = CaptureCoordinator()
    @Published var sheet: CaptureMode?
    /// Bumped by the meeting shortcut while the sheet is open: start or stop the recording.
    @Published private(set) var meetingToggle = 0
    /// Set when the shortcut opened the sheet: start recording right away.
    private(set) var startPending = false

    func present(_ mode: CaptureMode) {
        sheet = mode
    }

    /// Meeting shortcut: open the sheet and start, or start/stop within the open sheet.
    func toggleMeeting() {
        if sheet == nil { startPending = true; sheet = .meeting } else { meetingToggle += 1 }
    }

    func consumeStartPending() -> Bool {
        defer { startPending = false }
        return startPending
    }
}

/// Thread-safe sample store fed from audio threads.
private final class CaptureBuffers: @unchecked Sendable {
    private let lock = NSLock()
    private var system: [Float] = []
    private var mic: [Float] = []
    private var level: Float = 0

    func appendSystem(_ chunk: [Float]) { lock.withLock { system += chunk; level = max(level, AudioResampler.level(chunk)) } }
    func appendMic(_ chunk: [Float]) { lock.withLock { mic += chunk; level = max(level, AudioResampler.level(chunk)) } }
    func takeLevel() -> Float { lock.withLock { defer { level = 0 }; return level } }
    func take() -> (system: [Float], mic: [Float]) { lock.withLock { defer { system = []; mic = [] }; return (system, mic) } }
}

/// Records app/system audio (and optionally the microphone for meetings) into a 16 kHz mono WAV.
@MainActor
final class CaptureRecorder: ObservableObject {
    enum State: Equatable {
        case idle, starting, recording
        case failed(String, permission: Bool)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    @Published private(set) var apps: [CaptureApp] = []

    private let system = SystemAudioCapture()
    private let mic = MicCapture()
    private let buffers = CaptureBuffers()
    private var timer: Timer?
    private var startDate = Date()
    private var useMic = false
    private var appName: String?
    /// Bumped by `cancel()`: a `start()` suspended at an await sees it changed and tears down what it started.
    private var generation = 0

    func loadApps() async {
        do { apps = try await SystemAudioCapture.availableApps() } catch {
            if !ScreenCapturePermission.granted { state = .failed(CaptureError.permissionDenied.localizedDescription, permission: true) }
        }
    }

    func start(mode: CaptureMode, source: SystemAudioSource) async {
        if state == .starting || state == .recording { return }
        state = .starting
        let gen = generation
        useMic = mode == .meeting
        if case .app(let id) = source { appName = apps.first { $0.bundleID == id }?.name } else { appName = nil }
        _ = buffers.take()
        if useMic {
            let allowed = await MicCapture.ensureAccess()
            guard gen == generation else { return }
            guard allowed else {
                state = .failed("Acces la microfon refuzat. Activează-l în Setări Sistem.", permission: false); return
            }
        }
        system.onSamples = { [buffers] in buffers.appendSystem($0) }
        system.onStopped = { [weak self] error in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.finishTimer()
                self.state = .failed("Captura s-a oprit: \(error.localizedDescription)", permission: false)
            }
        }
        do { try await system.start(source) } catch {
            guard gen == generation else { return }
            let denied = (error as? CaptureError) == .permissionDenied
            state = .failed(error.localizedDescription, permission: denied); return
        }
        guard gen == generation else { await system.stop(); return }
        if useMic {
            mic.onSamples = { [buffers] in buffers.appendMic($0) }
            do { try mic.start() } catch {
                await system.stop()
                guard gen == generation else { return }
                state = .failed("Eroare microfon: \(error.localizedDescription)", permission: false); return
            }
        }
        startDate = Date()
        elapsed = 0
        state = .recording
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard self != nil else { timer.invalidate(); return }
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.elapsed = Date().timeIntervalSince(self.startDate)
                self.level = self.buffers.takeLevel()
            }
        }
    }

    /// Stops capture and writes the WAV; nil when nothing usable was captured.
    func stop() async -> (url: URL, title: String)? {
        guard state == .recording else { return nil }
        finishTimer()
        mic.stop()
        await system.stop()
        state = .idle
        let (sys, micSamples) = buffers.take()
        let samples = Self.mix(sys, micSamples)
        guard samples.count > Int(TranscriptPipeline.sampleRate) / 2 else {
            state = .failed(useMic ? "Nu s-a înregistrat sunet." : "Nu s-a înregistrat sunet. Verifică dacă aplicația redă audio.", permission: false)
            return nil
        }
        let now = Date()
        let stamp = Self.stamp(now)
        let title = useMic ? "Ședință \(stamp)" : "Audio \(appName ?? "sistem") \(stamp)"
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        let seconds = Calendar.current.component(.second, from: now)
        let url = VoiceRecorder.directory.appendingPathComponent(
            "\(safe).\(String(format: "%02d", seconds)) \(UUID().uuidString.prefix(4)).wav")
        do { try TranscriptPipeline.writeWAV(samples, to: url) } catch {
            state = .failed("Nu am putut salva înregistrarea: \(error.localizedDescription)", permission: false)
            return nil
        }
        return (url, title)
    }

    func cancel() async {
        generation += 1
        finishTimer()
        mic.stop()
        await system.stop()
        _ = buffers.take()
        if state == .recording || state == .starting { state = .idle }
    }

    private func finishTimer() { timer?.invalidate(); timer = nil; level = 0 }

    /// Sums both tracks (padding the shorter one) and keeps peaks in range.
    private static func mix(_ a: [Float], _ b: [Float]) -> [Float] {
        if b.isEmpty { return a }
        if a.isEmpty { return b }
        var out = [Float](repeating: 0, count: max(a.count, b.count))
        for i in out.indices {
            let v = (i < a.count ? a[i] : 0) + (i < b.count ? b[i] : 0)
            out[i] = max(-1, min(1, v))
        }
        return out
    }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f.string(from: date)
    }
}
