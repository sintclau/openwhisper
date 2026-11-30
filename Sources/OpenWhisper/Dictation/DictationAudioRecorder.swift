import AVFoundation

/// Captures microphone audio and converts it to 16 kHz mono Float32 for Whisper.
final class DictationAudioRecorder {
    static let sampleRate: Double = 16_000

    /// Called on an arbitrary thread with the RMS level (0...1) of each buffer.
    var onLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var running = false

    static var micStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    static func requestMicAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func start() throws {
        guard !running else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()

        let input = engine.inputNode
        AudioDevices.apply(uid: AppSettings.shared.inputDeviceUID, to: input)
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate,
                                            channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat)
        else { throw RecorderError.noInput }

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.handle(buffer, converter: converter, outFormat: outFormat)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        running = true
    }

    /// Stops capture and returns everything recorded so far.
    @discardableResult
    func stop() -> [Float] {
        if running {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
        }
        lock.lock(); defer { lock.unlock() }
        let result = samples
        samples = []
        return result
    }

    /// The last `seconds` of audio recorded so far (empty when not recording).
    func snapshot(lastSeconds seconds: Double) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return Array(samples.suffix(Int(seconds * Self.sampleRate)))
    }

    private func handle(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, outFormat: AVAudioFormat) {
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0], out.frameLength > 0 else { return }

        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()

        let rms = (chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count)).squareRoot()
        // Map roughly -50 dB...-10 dB onto 0...1.
        let db = 20 * log10(max(rms, 1e-6))
        onLevel?(min(max((db + 50) / 40, 0), 1))
    }

    enum RecorderError: LocalizedError {
        case noInput
        var errorDescription: String? { "Nu s-a găsit niciun microfon." }
    }
}
