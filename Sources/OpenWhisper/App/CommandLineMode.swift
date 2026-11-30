import Foundation

/// Headless command line interface, served by the same binary as the app (no UI, no Dock icon):
///   OpenWhisper transcribe <files…> [--format txt|md|srt|…] [--output <dir>] [--speakers N] [--language auto|auto-any|<cod>]
///                                   [--model <id>] [--no-diarize] [--translate] [--quiet]
///   OpenWhisper dictate-file <file> [--no-cleanup] [--model <id>] [--language <code>]
///   OpenWhisper models | --help
/// The legacy `--transcribe` / `--dictate-file` spellings are aliases (positional `S1=Name` enrolls a cluster's voice).
enum CommandLineMode {
    private struct UsageError: LocalizedError { let message: String; var errorDescription: String? { message } }

    private struct Options {
        var command = ""
        var files: [String] = []
        var labels: [String] = []
        var format: String?
        var output: String?
        var speakers = 0
        var language: String?
        var model: String?
        var diarize = true
        var cleanup = true
        var translate = false
        var quiet = false
    }

    private static let commands = ["transcribe", "dictate-file", "models", "help", "--help", "-h", "--transcribe", "--dictate-file"]

    static var isRequested: Bool {
        CommandLine.arguments.count >= 2 && commands.contains(CommandLine.arguments[1])
    }

    /// Runs the requested command and terminates the process.
    static func start() {
        // Dependencies (FluidAudio profiling) print to stdout; send all of that to stderr and keep
        // the real stdout for command results only.
        resultFD = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        Task {
            let code = await run(Array(CommandLine.arguments.dropFirst()))
            exit(code)
        }
    }

    private static var resultFD: Int32 = STDOUT_FILENO

    /// Shadows Swift.print inside this type: writes command output to the original stdout.
    private static func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
        let text = items.map { "\($0)" }.joined(separator: separator) + terminator
        FileHandle(fileDescriptor: resultFD, closeOnDealloc: false).write(Data(text.utf8))
    }

    private static func run(_ args: [String]) async -> Int32 {
        do {
            let o = try parse(args)
            switch o.command {
            case "models": listModels()
            case "dictate-file": try await dictate(o)
            case "transcribe": try await transcribe(o)
            default: print(usage)
            }
            return 0
        } catch let error as UsageError {
            log("Eroare: \(error.message)\nFolosește `openwhisper --help` pentru ajutor.")
            return 2
        } catch {
            log("Eroare: \(error.localizedDescription)")
            return 1
        }
    }

    // MARK: Parsing

    private static func parse(_ args: [String]) throws -> Options {
        var o = Options()
        let name = args[0]
        o.command = ["--transcribe": "transcribe", "--dictate-file": "dictate-file", "--help": "help", "-h": "help"][name] ?? name
        var it = args.dropFirst().makeIterator()
        func value(_ flag: String) throws -> String {
            guard let v = it.next() else { throw UsageError(message: "\(flag) cere o valoare.") }
            return v
        }
        while let a = it.next() {
            switch a {
            case "--format", "-f": o.format = try value(a).lowercased()
            case "--output", "-o": o.output = try value(a)
            case "--speakers": o.speakers = Int(try value(a)) ?? -1
            case "--language", "-l":
                let code = try value(a).lowercased()
                guard Languages.isValid(code) else { throw UsageError(message: "Limbă necunoscută: \(code). Folosește auto, auto-any sau un cod Whisper (ro, en, de, hu…).") }
                o.language = code
            case "--model", "-m": o.model = try value(a)
            case "--no-diarize": o.diarize = false
            case "--no-cleanup": o.cleanup = false
            case "--translate": o.translate = true
            case "--quiet", "-q": o.quiet = true
            case "--help", "-h": o.command = "help"
            default:
                if a.hasPrefix("-") && a != "-" { throw UsageError(message: "Opțiune necunoscută: \(a)") }
                if a.contains("="), !FileManager.default.fileExists(atPath: a) { o.labels.append(a) } else { o.files.append(a) }
            }
        }
        if o.speakers < 0 { throw UsageError(message: "--speakers cere un număr întreg.") }
        // Per-process overrides: the stored settings are never touched.
        AppSettings.Overrides.model = o.model
        AppSettings.Overrides.language = o.language
        AppSettings.Overrides.translate = o.translate
        return o
    }

    private static let usage = """
    OpenWhisper — transcriere locală din linia de comandă

    Folosire:
      openwhisper transcribe <fișiere…> [opțiuni]
      openwhisper dictate-file <fișier> [--no-cleanup]
      openwhisper models
      openwhisper --help

    Opțiuni transcribe:
      -f, --format <txt|md|srt|…>   formatul rezultatului (implicit txt)
      -o, --output <folder>         scrie <nume>.<ext> în folder (altfel afișează la ieșirea standard)
          --speakers <N>            numărul de vorbitori, dacă îl știi (implicit: automat)
      -l, --language <cod|auto|auto-any>
                                    limba: cod Whisper (ro, en, de, hu…), auto = detectare între limbile alese
                                    în setări (implicit ro+en), auto-any = orice limbă (implicit: setarea aplicației;
                                    Parakeet o detectează singur)
      -m, --model <id>              modelul (vezi `openwhisper models`), fără a schimba setările
          --no-diarize              fără separarea vorbitorilor (un singur vorbitor)
          --translate               traducere în engleză (doar modelele Whisper)
      -q, --quiet                   fără mesaje de progres

    Opțiuni dictate-file: --no-cleanup (fără curățare LLM), --model, --language.
    Progresul și erorile merg la ieșirea de erori; rezultatul la ieșirea standard.
    """

    private static func log(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    // MARK: Commands

    private static func listModels() {
        let active = AppSettings.shared.activeModel
        for m in WhisperModels.all {
            let state = m.isDownloaded ? "descărcat" : "nedescărcat"
            print("\(m.id == active ? "*" : " ") \(m.id)\n    \(m.title) · \(m.sizeHint) · \(state) · \(m.note)")
        }
        print("\n* = modelul activ")
    }

    /// Prints each pipeline stage once.
    private final class StageLogger: @unchecked Sendable {
        private var last: PipelineStage?
        func callAsFunction(_ p: PipelineProgress) {
            guard p.stage != last else { return }
            last = p.stage
            CommandLineMode.log("· \(p.stage.title)")
        }
    }

    private static func transcribe(_ o: Options) async throws {
        guard !o.files.isEmpty else { throw UsageError(message: "Lipsește fișierul de transcris.") }
        let format = try exportFormat(o.format ?? "txt")
        let outputDir = try o.output.map { path -> URL in
            let dir = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let settings = AppSettings.shared
        let people = o.diarize ? await MainActor.run { SpeakerStore.shared.people } : []
        for (i, file) in o.files.enumerated() {
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw UsageError(message: "Fișierul nu există: \(file)") }
            let start = Date()
            let stage = StageLogger()
            let transcript = try await TranscriptPipeline.run(
                url: url, id: "cli-" + UUID().uuidString, speakerHint: o.speakers,
                vocabulary: settings.vocabularyTerms.joined(separator: ", "), people: people,
                threshold: Float(settings.speakerMatchThreshold), model: settings.activeModel,
                storeAudio: false, diarize: o.diarize
            ) { p in if !o.quiet { stage(p) } }

            for label in o.labels {
                let parts = label.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, let mean = transcript.clusterEmbeddings[parts[0]] else { continue }
                let samples = [mean] + transcript.paragraphs.filter { $0.clusterId == parts[0] }.compactMap(\.embedding)
                await MainActor.run { SpeakerStore.shared.enroll(name: parts[1], embeddings: samples) }
                log("Învățat: \(parts[0]) → \(parts[1]) (\(samples.count) mostre)")
            }

            let text = TranscriptExporter.render(transcript, as: format)
            if let outputDir {
                let target = outputDir.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
                    .appendingPathExtension(format.fileExtension)
                try text.write(to: target, atomically: true, encoding: .utf8)
                print(target.path)
            } else {
                if o.files.count > 1 { print("==> \(url.lastPathComponent) <==") }
                print(text, terminator: text.hasSuffix("\n") ? "" : "\n")
                if o.files.count > 1, i < o.files.count - 1 { print("") }
            }
            if !o.quiet {
                log(String(format: "Durată audio %.1fs, procesare %.1fs", transcript.duration, Date().timeIntervalSince(start)))
            }
        }
    }

    /// Accepts the format's raw value or file extension ("md" for Markdown).
    private static func exportFormat(_ name: String) throws -> ExportFormat {
        if let f = ExportFormat.allCases.first(where: { $0.rawValue == name || $0.fileExtension == name }) { return f }
        throw UsageError(message: "Format necunoscut „\(name)”. Disponibile: \(ExportFormat.allCases.map(\.fileExtension).joined(separator: ", ")).")
    }

    private static func dictate(_ o: Options) async throws {
        guard let file = o.files.first else { throw UsageError(message: "Lipsește fișierul audio.") }
        let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
        let samples = try await TranscriptPipeline.loadSamples(url)
        try await TranscriptionEngine.shared.prepare()
        let t0 = Date()
        let raw = try await TranscriptionEngine.shared.transcribeText(
            samples, prompt: AppSettings.shared.vocabularyTerms.joined(separator: ", "))
        let t1 = Date()
        print("RAW (\(String(format: "%.1fs", t1.timeIntervalSince(t0)))): \(raw)")
        guard o.cleanup else { return }
        await MainActor.run { MLXServer.shared.ensureRunning() }
        if AppSettings.shared.usesMLX { _ = await MLXServer.shared.waitUntilReady() }
        let t2 = Date()
        let cleaned = await DictationTextCleaner.shared.clean(raw)
        print("CLEAN (\(String(format: "%.1fs", Date().timeIntervalSince(t2)))): \(cleaned)")
        await MainActor.run { MLXServer.shared.stop() }
    }
}
