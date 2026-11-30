import FluidAudio
import Foundation

struct WhisperModelInfo: Identifiable {
    let id: String   // WhisperKit folder name, or `WhisperModels.parakeetId`
    let title: String
    let sizeHint: String
    let note: String

    var isParakeet: Bool { id == WhisperModels.parakeetId }

    /// Where the model is stored (WhisperKit under our support dir, Parakeet in FluidAudio's cache).
    var folder: URL {
        if isParakeet { return AsrModels.defaultCacheDirectory(for: .v3) }
        return AppSettings.supportDirectory
            .appendingPathComponent("models/models/argmaxinc/whisperkit-coreml", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }
    var isDownloaded: Bool {
        isParakeet ? AsrModels.modelsExist(at: folder, version: .v3) : FileManager.default.fileExists(atPath: folder.path)
    }
}

enum WhisperModels {
    /// NVIDIA Parakeet TDT 0.6B v3 (FluidAudio / Core ML), 25 European languages with automatic detection.
    static let parakeetId = "parakeet-v3"

    static let all: [WhisperModelInfo] = [
        .init(id: "openai_whisper-large-v3-v20240930_turbo", title: "Large v3 Turbo", sizeHint: "≈ 1,6 GB",
              note: "Rapid și precis (recomandat)"),
        .init(id: "openai_whisper-large-v3-v20240930", title: "Large v3", sizeHint: "≈ 3,1 GB",
              note: "Calitate maximă, mai lent"),
        .init(id: "openai_whisper-large-v3-v20240930_turbo_632MB", title: "Large v3 Turbo 632MB", sizeHint: "≈ 632 MB",
              note: "Versiune comprimată, memorie redusă"),
        .init(id: "openai_whisper-small", title: "Small", sizeHint: "≈ 480 MB",
              note: "Foarte rapid, precizie mai mică"),
        .init(id: parakeetId, title: "Parakeet v3", sizeHint: "≈ 500 MB",
              note: "Rapid, 25 limbi europene (detectare automată)"),
    ]

    static func title(for id: String) -> String {
        all.first { $0.id == id }?.title ?? id
    }
    static func isParakeet(_ id: String) -> Bool { id == parakeetId }
}
