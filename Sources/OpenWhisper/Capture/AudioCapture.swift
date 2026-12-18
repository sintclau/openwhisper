import AVFoundation
import AppKit
import CoreMedia
import ScreenCaptureKit

/// Converts audio buffers of any format to 16 kHz mono Float32 and reports an RMS level.
final class AudioResampler {
    static let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let outFormat = Self.outFormat else { return [] }
        if inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: outFormat)
            inputFormat = buffer.format
        }
        guard let converter,
              let out = AVAudioPCMBuffer(pcmFormat: outFormat,
                                         frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 1024)
        else { return [] }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0], out.frameLength > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }

    /// Maps roughly -50 dB...-10 dB onto 0...1.
    static func level(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        return min(max((20 * log10(max(rms, 1e-6)) + 50) / 40, 0), 1)
    }
}

/// Microphone capture (selected input device) delivering 16 kHz mono chunks.
final class MicCapture {
    var onSamples: (([Float]) -> Void)?
    private let engine = AVAudioEngine()
    private let resampler = AudioResampler()
    private var running = false

    func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        AudioDevices.apply(uid: AppSettings.shared.inputDeviceUID, to: input)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw DictationAudioRecorder.RecorderError.noInput }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let chunk = self.resampler.convert(buffer)
            if !chunk.isEmpty { self.onSamples?(chunk) }
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        running = true
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }

    /// Asks for microphone permission when needed; false if denied.
    static func ensureAccess() async -> Bool {
        switch DictationAudioRecorder.micStatus {
        case .authorized: return true
        case .notDetermined: return await DictationAudioRecorder.requestMicAccess()
        default: return false
        }
    }
}

/// What to capture through ScreenCaptureKit.
enum SystemAudioSource: Hashable {
    case all
    case app(String) // bundle identifier
}

struct CaptureApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    var id: String { bundleID }
    var icon: NSImage? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.icon }
}

enum CaptureError: LocalizedError {
    case permissionDenied, noDisplay, appGone
    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "OpenWhisper nu are permisiunea de înregistrare a ecranului și a sunetului de sistem."
        case .noDisplay: return "Nu am găsit niciun ecran de capturat."
        case .appGone: return "Aplicația aleasă nu mai rulează."
        }
    }
}

enum ScreenCapturePermission {
    static var granted: Bool { CGPreflightScreenCaptureAccess() }
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// System / per-app audio through ScreenCaptureKit, delivered as 16 kHz mono chunks.
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    var onSamples: (([Float]) -> Void)?
    var onStopped: ((Error) -> Void)?
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "ro.redevia.openwhisper.system-audio")
    private let resampler = AudioResampler()

    /// Running GUI apps that ScreenCaptureKit can capture, sorted by name.
    static func availableApps() async throws -> [CaptureApp] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let own = Bundle.main.bundleIdentifier
        // Several processes can share a bundle id (e.g. two instances of an app); keep the one with a Dock icon.
        let running = Dictionary(NSWorkspace.shared.runningApplications
            .compactMap { app in app.bundleIdentifier.map { ($0, app) } },
            uniquingKeysWith: { a, b in a.activationPolicy == .regular ? a : b })
        var seen = Set<String>()
        return content.applications.compactMap { app -> CaptureApp? in
            guard !app.bundleIdentifier.isEmpty, app.bundleIdentifier != own, seen.insert(app.bundleIdentifier).inserted,
                  running[app.bundleIdentifier]?.activationPolicy == .regular else { return nil }
            return CaptureApp(bundleID: app.bundleIdentifier, name: app.applicationName)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func start(_ source: SystemAudioSource) async throws {
        guard ScreenCapturePermission.granted || CGRequestScreenCaptureAccess() else { throw CaptureError.permissionDenied }
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) }
        catch { throw CaptureError.permissionDenied }
        guard let display = content.displays.first else { throw CaptureError.noDisplay }

        let filter: SCContentFilter
        switch source {
        case .all:
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        case .app(let id):
            guard let app = content.applications.first(where: { $0.bundleIdentifier == id }) else { throw CaptureError.appGone }
            filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Video can't be switched off; keep it tiny and slow.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        let stream = self.stream
        self.stream = nil
        try? await stream?.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, sampleBuffer.numSamples > 0,
              let desc = sampleBuffer.formatDescription?.audioStreamBasicDescription else { return }
        var asbd = desc
        guard let format = AVAudioFormat(streamDescription: &asbd),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleBuffer.numSamples))
        else { return }
        pcm.frameLength = pcm.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(sampleBuffer.numSamples),
                                                           into: pcm.mutableAudioBufferList) == noErr else { return }
        let chunk = resampler.convert(pcm)
        if !chunk.isEmpty { onSamples?(chunk) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        onStopped?(error)
    }
}
