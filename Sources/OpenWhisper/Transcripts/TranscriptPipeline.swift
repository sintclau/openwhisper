import AVFoundation
import FluidAudio
import Foundation
import WhisperKit

enum PipelineStage: Int {
    case converting, models, diarizing, transcribing, identifying

    var title: String {
        switch self {
        case .converting: return "Conversie audio"
        case .models: return "Descarc modelele (doar prima dată)"
        case .diarizing: return "Separ vorbitorii"
        case .transcribing: return "Transcriu"
        case .identifying: return "Identific vorbitorii"
        }
    }
}

struct PipelineProgress: Sendable {
    var stage: PipelineStage
    var fraction: Double?
}

enum PipelineError: LocalizedError {
    case noAudio, tooShort

    var errorDescription: String? {
        switch self {
        case .noAudio: return "Fișierul nu conține o pistă audio."
        case .tooShort: return "Fișierul audio este prea scurt."
        }
    }
}

/// File -> labeled transcript. All heavy work runs off the main actor.
enum TranscriptPipeline {
    static let sampleRate = 16_000.0
    private struct Word { var text: String; var start: Double; var end: Double }

    static func run(
        url: URL, id: String, speakerHint: Int, vocabulary: String, people: [SpeakerPerson],
        threshold: Float, model: String, storeAudio: Bool = true, diarize: Bool = true,
        progress: @escaping @Sendable (PipelineProgress) -> Void
    ) async throws -> Transcript {
        progress(.init(stage: .converting, fraction: nil))
        let samples = try await loadSamples(url)
        guard samples.count > Int(sampleRate) / 2 else { throw PipelineError.tooShort }
        try Task.checkCancellation()
        if storeAudio {
            TranscriptStorage.createDirectory(for: id)
            try writeWAV(samples, to: TranscriptStorage.audioURL(for: id))
        }
        let duration = Double(samples.count) / sampleRate

        progress(.init(stage: .models, fraction: nil))
        var config = OfflineDiarizerConfig()
        if speakerHint > 0 { config.clustering.numSpeakers = speakerHint }
        let diarizer = diarize ? OfflineDiarizerManager(config: config) : nil
        try await diarizer?.prepareModels()
        try await TranscriptionEngine.shared.prepare()
        try Task.checkCancellation()

        progress(.init(stage: .diarizing, fraction: 0))
        var segments: [TimedSpeakerSegment] = []
        var clusterFallback: [String: [Float]] = [:]
        do {
            if let diarizer {
                let result = try await diarizer.process(audio: samples) { done, total in
                    progress(.init(stage: .diarizing, fraction: total > 0 ? Double(done) / Double(total) : nil))
                }
                segments = result.segments
                clusterFallback = result.speakerDatabase ?? [:]
            }
        } catch OfflineDiarizationError.noSpeechDetected {
            segments = []
        }
        try Task.checkCancellation()

        var paragraphs: [Paragraph] = []
        let turns = speakerTurns(segments, duration: duration)
        let debug = ProcessInfo.processInfo.environment["OPENWHISPER_DEBUG"] != nil
        if debug { for t in turns { print(String(format: "   turn %@ %.1f-%.1f", t.speaker, t.start, t.end)) } }
        for (i, turn) in turns.enumerated() {
            progress(.init(stage: .transcribing, fraction: Double(i) / Double(turns.count)))
            try Task.checkCancellation()
            paragraphs += try await transcribeTurn(turn, samples: samples, vocabulary: vocabulary)
        }

        progress(.init(stage: .identifying, fraction: 0))
        if let diarizer { try await embed(&paragraphs, samples: samples, diarizer: diarizer, duration: duration, progress: progress) }

        paragraphs.sort { $0.start < $1.start }
        refineClusters(&paragraphs)

        var clusterEmbeddings: [String: [Float]] = [:]
        for cluster in Set(paragraphs.map(\.clusterId)) {
            let ps = paragraphs.filter { $0.clusterId == cluster && $0.embedding != nil }
            let mean = Vec.mean(ps.compactMap(\.embedding), weights: ps.map { Float($0.end - $0.start) })
            if let m = mean ?? clusterFallback[cluster].map(Vec.normalized) { clusterEmbeddings[cluster] = m }
        }

        var transcript = Transcript(
            id: id, title: url.deletingPathExtension().lastPathComponent, date: Date(), duration: duration,
            model: model, paragraphs: paragraphs, clusterEmbeddings: clusterEmbeddings)
        transcript.clusterNames = SpeakerMatcher.assignClusters(clusterEmbeddings, people: people, threshold: threshold)
        for i in transcript.paragraphs.indices {
            transcript.paragraphs[i].speakerName = transcript.clusterNames[transcript.paragraphs[i].clusterId]
        }
        SpeakerMatcher.reidentify(&transcript, people: people, threshold: threshold)
        return transcript
    }

    // MARK: Audio

    /// Decodes any audio/video file to 16 kHz mono Float via AVAssetReader (ffmpeg / FluidAudio converter as fallback).
    static func loadSamples(_ url: URL) async throws -> [Float] {
        do {
            return try await readWithAssetReader(url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // AVFoundation can't read it (ogg, opus, webm, flac…): try ffmpeg, then FluidAudio's converter.
            if let samples = try? await FFmpegDecoder.decode(url), !samples.isEmpty { return samples }
            try Task.checkCancellation()
            if case PipelineError.noAudio = error { throw error }
            return try AudioConverter().resampleAudioFile(url)
        }
    }

    private static func readWithAssetReader(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw PipelineError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? PipelineError.noAudio }

        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let count = length / MemoryLayout<Float>.size
            var chunk = [Float](repeating: 0, count: count)
            let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: base)
            }
            if status == kCMBlockBufferNoErr { samples.append(contentsOf: chunk) }
        }
        if reader.status == .failed { throw reader.error ?? PipelineError.noAudio }
        return samples
    }

    /// Streams a 16 kHz mono 16-bit WAV to disk in chunks (no full-size intermediate copies).
    static func writeWAV(_ samples: [Float], to url: URL) throws {
        func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        let fm = FileManager.default
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forWritingTo: tmp)
            defer { try? handle.close() }
            let dataSize = UInt32(samples.count * 2)
            var header = Data("RIFF".utf8)
            header += le(UInt32(36) + dataSize) + Data("WAVEfmt ".utf8) + le(UInt32(16)) + le(UInt16(1)) + le(UInt16(1))
            header += le(UInt32(sampleRate)) + le(UInt32(sampleRate) * 2) + le(UInt16(2)) + le(UInt16(16))
            header += Data("data".utf8) + le(dataSize)
            try handle.write(contentsOf: header)
            let chunk = 1 << 18
            var start = 0
            while start < samples.count {
                let end = min(start + chunk, samples.count)
                var pcm = Data(count: (end - start) * 2)
                pcm.withUnsafeMutableBytes { raw in
                    let out = raw.bindMemory(to: Int16.self)
                    for i in start..<end { out[i - start] = Int16(max(-1, min(1, samples[i])) * 32767).littleEndian }
                }
                try handle.write(contentsOf: pcm)
                start = end
            }
            try handle.close()
            try? fm.removeItem(at: url)
            try fm.moveItem(at: tmp, to: url)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    // MARK: Alignment

    private struct Turn { var speaker: String; var start: Double; var end: Double; var isGap = false }

    /// Merges touching diarizer segments of the same speaker into turns. Segments separated by a real
    /// pause stay apart: the diarizer may have glued two similar voices, and Whisper detects language per turn.
    /// Overlapping speech is cut so every second is transcribed once, and stretches the diarizer
    /// considered silent (often quiet or distant speech) become turns of the preceding speaker.
    private static func speakerTurns(_ segments: [TimedSpeakerSegment], duration: Double) -> [Turn] {
        var turns: [Turn] = []
        for s in segments.sorted(by: { $0.startTimeSeconds < $1.startTimeSeconds }) {
            var a = Double(s.startTimeSeconds)
            let b = min(Double(s.endTimeSeconds), duration)
            if let last = turns.last { a = max(a, last.end) }
            guard b - a > 0.3 else { continue }
            if let last = turns.last, last.speaker == s.speakerId, a - last.end <= 0.3 {
                turns[turns.count - 1].end = b
            } else {
                turns.append(Turn(speaker: s.speakerId, start: a, end: b))
            }
        }
        guard !turns.isEmpty else { return [Turn(speaker: "S1", start: 0, end: duration)] }

        var filled: [Turn] = []
        var cursor = 0.0
        for t in turns + [Turn(speaker: turns[turns.count - 1].speaker, start: duration, end: duration)] {
            if t.start - cursor >= 2.5 {
                filled.append(Turn(speaker: filled.last?.speaker ?? t.speaker, start: cursor, end: t.start, isGap: true))
            }
            if t.end > t.start { filled.append(t) }
            cursor = max(cursor, t.end)
        }
        return filled
    }

    /// Typical Whisper hallucinations on silence/noise (subtitle credits, outros).
    private static let hallucinations = ["subtitr", "субтитр", "dimatorzok", "amara.org", "vizionare", "abonează", "thanks for watching", "thank you for watching"]

    /// `strict` is used for stretches the diarizer found no speech in: keep only confident text there.
    private static func isHallucination(_ seg: TranscriptionSegment, strict: Bool) -> Bool {
        let text = seg.text.lowercased()
        if hallucinations.contains(where: text.contains) { return true }
        if strict && (seg.noSpeechProb > 0.4 || seg.avgLogprob < -0.8) { return true }
        if seg.noSpeechProb > 0.6 && seg.avgLogprob < -1 { return true }
        return seg.avgLogprob < -1.2 || seg.compressionRatio > 2.6
    }

    /// Transcribes one speaker turn on its own, so the language is detected per turn
    /// and timestamps can't drift outside it. Long turns are split into paragraphs.
    private static func transcribeTurn(_ turn: Turn, samples: [Float], vocabulary: String) async throws -> [Paragraph] {
        guard turn.end - turn.start >= 0.5 else { return [] }
        let pad = 0.2
        let from = max(0, Int((turn.start - pad) * sampleRate))
        let to = min(samples.count, Int((turn.end + pad) * sampleRate))
        guard to > from else { return [] }
        let offset = Double(from) / sampleRate

        let segments = try await TranscriptionEngine.shared.transcribe(
            Array(samples[from..<to]), selection: AppSettings.shared.transcriptSelection,
            prompt: vocabulary.isEmpty ? nil : vocabulary, wordTimestamps: true)

        var words: [Word] = []
        for seg in segments where !isHallucination(seg, strict: turn.isGap) && !IgnoredSegments.matchesPhrase(seg.text) {
            if let ws = seg.words, !ws.isEmpty {
                words += ws.map { Word(text: $0.word, start: Double($0.start) + offset, end: Double($0.end) + offset) }
            } else {
                words.append(Word(text: seg.text, start: Double(seg.start) + offset, end: Double(seg.end) + offset))
            }
        }
        words = words.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }

        var result: [Paragraph] = []
        var current: (start: Double, end: Double, text: String, words: [TimedWord])?
        func flush() {
            guard let c = current else { return }
            let text = TextReplacements.apply(c.text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            if !text.isEmpty && !IgnoredSegments.shouldDrop(text: text) {
                let start = max(turn.start, c.start), end = min(turn.end, c.end)
                var para = Paragraph(start: start, end: max(end, start + 0.1), text: text, clusterId: turn.speaker)
                para.words = c.words
                FillerWords.autoClean(&para)
                result.append(para)
            }
            current = nil
        }
        for w in words {
            let timed = TimedWord(text: w.text.trimmingCharacters(in: .whitespaces), start: w.start, end: w.end)
            if let c = current, w.start - c.end <= 2, w.end - c.start <= 60 {
                current = (c.start, max(c.end, w.end), c.text + w.text, c.words + [timed])
            } else {
                flush()
                current = (w.start, w.end, w.text, [timed])
            }
        }
        flush()
        return result
    }

    // MARK: Embeddings

    /// Fixes diarizer merges: a paragraph whose voice doesn't resemble the rest of its cluster
    /// (leave-one-out cosine) moves to the most similar other cluster, or starts a new one.
    private static func refineClusters(_ paragraphs: inout [Paragraph]) {
        let keepThreshold: Float = 0.5, joinThreshold: Float = 0.6
        func means(excluding skip: Int?) -> [String: [Float]] {
            var groups: [String: [[Float]]] = [:]
            for (i, p) in paragraphs.enumerated() where i != skip {
                if let e = p.embedding { groups[p.clusterId, default: []].append(e) }
            }
            return groups.compactMapValues { Vec.mean($0, weights: Array(repeating: 1, count: $0.count)) }
        }
        var nextId = (paragraphs.compactMap { Int($0.clusterId.dropFirst()) }.max() ?? 0) + 1
        // A few passes: moving one paragraph changes the other clusters' means.
        for _ in 0..<3 {
        var changed = false
        for i in paragraphs.indices {
            guard let e = paragraphs[i].embedding, paragraphs[i].end - paragraphs[i].start >= 2 else { continue }
            let others = means(excluding: i)
            if let own = others[paragraphs[i].clusterId], Vec.dot(e, Vec.normalized(own)) >= keepThreshold { continue }
            if others[paragraphs[i].clusterId] == nil { continue } // sole member: nothing to compare against
            let best = others.map { ($0.key, Vec.dot(e, Vec.normalized($0.value))) }.max { $0.1 < $1.1 }
            if let best, best.0 != paragraphs[i].clusterId, best.1 >= joinThreshold {
                paragraphs[i].clusterId = best.0
            } else {
                paragraphs[i].clusterId = "S\(nextId)"
                nextId += 1
            }
            changed = true
        }
        if !changed { break }
        }
    }

    /// Embeds every paragraph of at least 1.5 s using the offline diarizer's WeSpeaker model.
    private static func embed(
        _ paragraphs: inout [Paragraph], samples: [Float], diarizer: OfflineDiarizerManager,
        duration: Double, progress: @escaping @Sendable (PipelineProgress) -> Void
    ) async throws {
        let eligible = paragraphs.indices.filter {
            paragraphs[$0].end - paragraphs[$0].start >= 1.5 && paragraphs[$0].start < duration - 0.2
        }
        guard !eligible.isEmpty else { return }
        let source = ArrayAudioSampleSource(samples: samples)
        let batch = 24
        for offset in stride(from: 0, to: eligible.count, by: batch) {
            try Task.checkCancellation()
            let idx = Array(eligible[offset..<min(offset + batch, eligible.count)])
            let spans = idx.map { paragraphs[$0].start..<min(paragraphs[$0].end, duration) }
            let embeddings = try await diarizer.embedSpans(audioSource: source, spans: spans)
            for (i, e) in zip(idx, embeddings) { paragraphs[i].embedding = Vec.normalized(e) }
            progress(.init(stage: .identifying, fraction: Double(offset + idx.count) / Double(eligible.count)))
        }
    }
}
