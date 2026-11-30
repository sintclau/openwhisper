import Foundation

/// While recording, re-transcribes the tail of the buffer about once a second (like `LiveCaptionController`)
/// and reports the partial text. Cancelled as soon as recording ends so it never delays the final pass.
@MainActor
final class DictationLivePreview {
    private var task: Task<Void, Never>?
    private let window = 12.0 // seconds of audio per pass: keeps each pass short enough to stay cancel-friendly

    func start(snapshot: @escaping @Sendable (Double) -> [Float], onText: @escaping (String) -> Void) {
        stop()
        let window = window
        task = Task { [weak self] in
            var last = ""
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let samples = snapshot(window)
                // Skip silence (Whisper hallucinates on it) and clips too short to say anything.
                guard !Task.isCancelled, self != nil, samples.count >= 12_000,
                      LiveCaptionController.rms(samples.suffix(32_000)) >= 0.003,
                      let segments = try? await LiveCaptionController.transcribe(samples, selection: AppSettings.shared.dictationSelection), !Task.isCancelled else { continue }
                let text = LiveCaptionController.join(segments)
                if !text.isEmpty, text != last { last = text; onText(text) }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
