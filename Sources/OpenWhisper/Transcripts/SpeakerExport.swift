import AVFoundation
import Foundation

/// Podcast-style export: one text file and/or one time-aligned audio file per speaker.
enum SpeakerExport {
    enum AudioFormat: String, CaseIterable, Identifiable {
        case wav, m4a
        var id: String { rawValue }
        var title: String { self == .wav ? "WAV (fără pierderi)" : "M4A (AAC)" }
    }

    struct Request {
        var text = true
        var audio: AudioFormat? = .wav
        var timestamps = false
    }

    /// Speaker names in order of first appearance.
    static func speakers(in t: Transcript) -> [String] {
        var seen: Set<String> = []
        return t.paragraphs.map(\.displayName).filter { seen.insert($0).inserted }
    }

    /// Writes the files into `folder` and returns them. Blocking: call from a background task.
    static func export(_ t: Transcript, request: Request, to folder: URL, progress: (Double) -> Void = { _ in }) throws -> [URL] {
        let names = speakers(in: t)
        var written: [URL] = []
        var used: Set<String> = []
        for (n, name) in names.enumerated() {
            let ps = t.paragraphs.filter { $0.displayName == name }
            var base = "\(t.title) - \(name)".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            while !used.insert(base.lowercased()).inserted { base += " (2)" }
            func step(_ f: Double) { progress((Double(n) + f) / Double(names.count)) }

            if request.text {
                let body = ps.map { request.timestamps ? "[\(TimeFormat.clock($0.start))] \($0.text)" : $0.text }.joined(separator: "\n\n") + "\n"
                let url = folder.appendingPathComponent(base).appendingPathExtension("txt")
                try body.write(to: url, atomically: true, encoding: .utf8)
                written.append(url)
            }
            if let format = request.audio {
                let url = folder.appendingPathComponent(base).appendingPathExtension(format.rawValue)
                try writeAudio(from: TranscriptStorage.audioURL(for: t.id), to: url, format: format,
                               segments: ps.map { ($0.start, $0.end) }, progress: { step($0) })
                written.append(url)
            }
            step(1)
        }
        return written
    }

    /// Copies the source audio, silencing everything outside `segments` so the track stays aligned.
    private static func writeAudio(from source: URL, to dest: URL, format: AudioFormat,
                                   segments: [(Double, Double)], progress: (Double) -> Void) throws {
        let input = try AVAudioFile(forReading: source)
        let pcm = input.processingFormat
        let rate = pcm.sampleRate
        var settings = input.fileFormat.settings
        if format == .m4a {
            settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                        AVNumberOfChannelsKey: Int(pcm.channelCount), AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        }
        // Merged frame ranges to keep.
        var keep: [(Int64, Int64)] = []
        for s in segments.sorted(by: { $0.0 < $1.0 }) {
            let a = Int64(max(0, s.0) * rate), b = Int64(max(0, s.1) * rate)
            if let last = keep.last, a <= last.1 { keep[keep.count - 1].1 = max(last.1, b) } else { keep.append((a, b)) }
        }

        let output = try AVAudioFile(forWriting: dest, settings: settings, commonFormat: pcm.commonFormat, interleaved: pcm.isInterleaved)
        let chunk: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: chunk) else { return }
        var position: Int64 = 0
        while position < input.length {
            try input.read(into: buffer, frameCount: chunk)
            let n = Int64(buffer.frameLength)
            if n == 0 { break }
            if let channels = buffer.floatChannelData {
                var cursor = position
                func silence(_ from: Int64, _ to: Int64) {
                    guard to > from else { return }
                    for c in 0..<Int(pcm.channelCount) {
                        (channels[c] + Int(from - position)).update(repeating: 0, count: Int(to - from))
                    }
                }
                for r in keep where r.1 > position && r.0 < position + n {
                    silence(cursor, min(max(cursor, r.0), position + n))
                    cursor = max(cursor, r.1)
                }
                silence(cursor, position + n)
            }
            try output.write(from: buffer)
            position += n
            progress(Double(position) / Double(max(1, input.length)))
        }
    }
}
