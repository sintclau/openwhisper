import Foundation

struct TranscriptFolder: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
}

/// User folders ("Foldere") for organizing transcripts; the list lives in folders.json.
@MainActor
final class FolderStore: ObservableObject {
    static let shared = FolderStore()

    /// Prefix of the drag payload for a transcript id.
    static let dragPrefix = "openwhisper-transcript:"

    @Published private(set) var folders: [TranscriptFolder] = []

    private var fileURL: URL { AppSettings.supportDirectory.appendingPathComponent("folders.json") }

    private init() {
        if let data = try? Data(contentsOf: fileURL), let list = try? JSONDecoder().decode([TranscriptFolder].self, from: data) {
            folders = list
        }
    }

    func name(of id: UUID?) -> String? { folders.first { $0.id == id }?.name }

    @discardableResult
    func add(_ name: String) -> TranscriptFolder? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let folder = TranscriptFolder(name: name)
        folders.append(folder)
        save()
        return folder
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].name = name
        save()
    }

    /// Removes the folder; its transcripts go back to "Transcrieri" (not deleted).
    func delete(_ id: UUID) {
        TranscriptLibrary.shared.clearFolder(id)
        folders.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(folders) { try? data.write(to: fileURL, options: .atomic) }
    }
}

extension TranscriptLibrary {
    /// Moves a transcript into a folder (nil = remove from folders).
    func move(_ id: String, toFolder folder: UUID?) {
        guard let current = items.first(where: { $0.id == id }), current.folderId != folder else { return }
        update(id) { $0.folderId = folder }
    }

    func clearFolder(_ folder: UUID) {
        for item in items where item.folderId == folder { move(item.id, toFolder: nil) }
    }

    func setFavorite(_ id: String, _ value: Bool) {
        update(id) { $0.isFavorite = value ? true : nil }
    }
}
