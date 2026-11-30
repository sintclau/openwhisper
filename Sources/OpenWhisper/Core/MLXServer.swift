import Foundation
import SwiftUI

/// Launches and supervises a local `mlx_lm.server` (only a process it spawned itself is ever terminated).
@MainActor
final class MLXServer: ObservableObject {
    static let shared = MLXServer()

    enum Status: Equatable {
        case stopped, starting, ready, failed(String), notInstalled

        var label: String {
            switch self {
            case .stopped: "Server oprit"
            case .starting: "Se pornește (prima rulare descarcă modelul, ~4 GB)…"
            case .ready: "Server pornit"
            case .failed(let m): "Eroare: \(m)"
            case .notInstalled: "mlx-lm nu este instalat"
            }
        }
        var color: Color {
            switch self {
            case .ready: .green
            case .starting: .orange
            case .stopped: .gray
            case .failed, .notInstalled: .red
            }
        }
    }

    @Published private(set) var status: Status = .stopped

    private var process: Process?
    private var launchedConfig: String?
    private var startTask: Task<Void, Never>?
    /// Identifies the current `startTask`, so a finished older task never clears a newer one.
    private var startToken = UUID()

    private var settings: AppSettings { AppSettings.shared }
    private var config: String { "\(settings.mlxModel)|\(settings.mlxPort)" }

    private static func findBinary() -> String? {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin"]
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.map { $0 + "/mlx_lm.server" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func isReachable() async -> Bool {
        (try? await DictationTextCleaner.listModels(baseURL: "http://127.0.0.1:\(settings.mlxPort)")) != nil
    }

    /// Starts the server if the MLX backend and cleanup are enabled and nothing answers on the port.
    /// `force` ignores the cleanup toggle (AI features in the transcript view need the server too).
    func ensureRunning(force: Bool = false) {
        guard settings.usesMLX, force || settings.cleanupEnabled else { return }
        if launchedConfig != nil, launchedConfig != config { stop() }
        if startTask != nil || status == .starting { return }
        if status == .ready, process?.isRunning == true { return }
        let token = UUID()
        startToken = token
        startTask = Task {
            await start()
            if startToken == token { startTask = nil }
        }
    }

    /// Stops our own child (if any) and starts again with the current settings.
    func restart() {
        startTask?.cancel()
        startTask = nil
        startToken = UUID()
        stop()
        ensureRunning()
    }

    /// Process id of the server answering on our port: our own child, or one started elsewhere (lsof lookup).
    var serverPID: pid_t? {
        if let process, process.isRunning { return process.processIdentifier }
        guard status == .ready else { return nil }
        if let cachedPID, kill(cachedPID, 0) == 0 { return cachedPID }
        let lsof = Process()
        lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        lsof.arguments = ["-t", "-nP", "-iTCP:\(settings.mlxPort)", "-sTCP:LISTEN"]
        let pipe = Pipe()
        lsof.standardOutput = pipe
        lsof.standardError = FileHandle.nullDevice
        guard (try? lsof.run()) != nil else { return nil }
        lsof.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        cachedPID = out.split(whereSeparator: \.isNewline).first.flatMap { pid_t($0) }
        return cachedPID
    }
    private var cachedPID: pid_t?

    func stop() {
        if process?.isRunning == true { process?.terminate() }
        process = nil
        launchedConfig = nil
        status = .stopped
    }

    /// Waits until the server answers (or startup fails/gets cancelled). Returns true when ready.
    func waitUntilReady() async -> Bool {
        while status == .starting || startTask != nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        return status == .ready
    }

    private func start() async {
        guard process?.isRunning != true else { return }
        if await isReachable() { status = .ready; return }
        // Re-check after the await: a newer start may have launched the server, or this one was cancelled.
        guard !Task.isCancelled, process?.isRunning != true else { return }
        guard let binary = Self.findBinary() else { status = .notInstalled; return }
        status = .starting
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = ["--model", settings.mlxModel, "--host", "127.0.0.1", "--port", String(settings.mlxPort)]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        proc.environment = env
        let logURL = AppSettings.supportDirectory.appendingPathComponent("mlx-server.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let log = try? FileHandle(forWritingTo: logURL) {
            proc.standardOutput = log
            proc.standardError = log
        }
        proc.terminationHandler = { [weak self] p in
            Task { @MainActor in
                guard let self, self.process === p else { return }
                self.process = nil
                self.launchedConfig = nil
                if self.status != .stopped { self.status = .failed("serverul s-a oprit (vezi mlx-server.log)") }
            }
        }
        do { try proc.run() } catch {
            status = .failed(error.localizedDescription)
            return
        }
        process = proc
        launchedConfig = config

        // Model load takes 10-30 s; the very first run also downloads the weights, so allow 10 minutes.
        let deadline = Date().addingTimeInterval(600)
        while Date() < deadline, !Task.isCancelled, process === proc, proc.isRunning {
            if await isReachable() { status = .ready; return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        if process === proc, status == .starting { status = .failed("timeout la pornire") }
    }
}
