import Foundation

struct DictationEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    let date: Date
    let raw: String
    let cleaned: String
}

/// Last dictations, persisted as JSON in the app support directory.
enum DictationHistoryStore {
    static let limit = 200
    private static var url: URL { AppSettings.supportDirectory.appendingPathComponent("dictation-history.json") }

    static func load() -> [DictationEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DictationEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [DictationEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
