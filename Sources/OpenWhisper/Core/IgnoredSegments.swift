import Foundation

/// Phrases (typical Whisper hallucinations) and very short segments dropped from transcripts.
/// Thread-safe; the configuration lives in ignored-segments.json in the support directory.
enum IgnoredSegments {
    struct Config: Codable, Equatable {
        var enabled = true
        /// Plain phrases, or regular expressions written as /pattern/.
        var phrases: [String] = IgnoredSegments.defaultPhrases
        /// Drop paragraphs with fewer words than this (0 = off).
        var minWords = 0
    }

    static let defaultPhrases = [
        "Subtitrare realizată de", "Mulțumesc pentru vizionare", "Thanks for watching", "Amara.org",
    ]

    private static let lock = NSLock()
    private static var cache: Config?
    private static var compiled: (phrases: [String], regexes: [NSRegularExpression])?

    private static var fileURL: URL { AppSettings.supportDirectory.appendingPathComponent("ignored-segments.json") }

    static func load() -> Config {
        lock.lock(); defer { lock.unlock() }
        return configLocked()
    }

    static func save(_ config: Config) {
        lock.lock(); defer { lock.unlock() }
        cache = config
        compiled = nil
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(config) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// True when the whole text should be discarded: it contains an ignored phrase (and is not much longer
    /// than it, so real speech that merely quotes one survives) or has fewer than `minWords` words.
    static func shouldDrop(text: String) -> Bool {
        let config = load()
        guard config.enabled else { return false }
        if matchesPhrase(text) { return true }
        return config.minWords > 0 && text.split(whereSeparator: \.isWhitespace).count < config.minWords
    }

    /// Phrase/pattern test only (no minimum-word rule); use it on raw Whisper segments.
    static func matchesPhrase(_ text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard configLocked().enabled else { return false }
        let c = compiledLocked()
        let norm = normalize(text)
        for phrase in c.phrases where norm.contains(phrase) && norm.count <= phrase.count + 40 { return true }
        let range = NSRange(text.startIndex..., in: text)
        return c.regexes.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    // MARK: Internals

    private static func configLocked() -> Config {
        if let cache { return cache }
        var config = Config()
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode(Config.self, from: data) { config = decoded }
        cache = config
        return config
    }

    private static func compiledLocked() -> (phrases: [String], regexes: [NSRegularExpression]) {
        if let compiled { return compiled }
        var plain: [String] = [], regexes: [NSRegularExpression] = []
        for raw in configLocked().phrases {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.count > 2, p.hasPrefix("/"), p.hasSuffix("/") {
                if let re = try? NSRegularExpression(pattern: String(p.dropFirst().dropLast()), options: [.caseInsensitive]) { regexes.append(re) }
            } else if !p.isEmpty {
                plain.append(normalize(p))
            }
        }
        compiled = (plain, regexes)
        return (plain, regexes)
    }

    /// Lowercase, no diacritics, punctuation collapsed to single spaces.
    private static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Observable wrapper used by the settings pane.
@MainActor
final class IgnoredSegmentsModel: ObservableObject {
    static let shared = IgnoredSegmentsModel()
    @Published var config = IgnoredSegments.load() {
        didSet { if config != oldValue { IgnoredSegments.save(config) } }
    }
}
