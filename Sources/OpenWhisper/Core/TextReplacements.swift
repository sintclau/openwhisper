import Foundation

struct ReplacementRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var enabled = true
    /// One or more comma-separated variants to look for.
    var find: String
    var replace: String
    var wholeWords = true
    var ignoreCase = true

    var variants: [String] {
        find.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// Find & replace rules applied to transcripts and dictations. Thread-safe; rules live in replacements.json.
enum TextReplacements {
    private static let lock = NSLock()
    private static var cache: [ReplacementRule]?
    private static var compiled: [(NSRegularExpression, String)]?

    private static var fileURL: URL { AppSettings.supportDirectory.appendingPathComponent("replacements.json") }

    static func loadRules() -> [ReplacementRule] {
        lock.lock(); defer { lock.unlock() }
        return rulesLocked()
    }

    static func saveRules(_ rules: [ReplacementRule]) {
        lock.lock(); defer { lock.unlock() }
        cache = rules
        compiled = nil
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(rules) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// Applies every enabled rule in order.
    static func apply(_ text: String) -> String {
        lock.lock()
        if compiled == nil { compiled = compile(rulesLocked()) }
        let patterns = compiled ?? []
        lock.unlock()
        var result = text
        for (regex, template) in patterns {
            result = regex.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: template)
        }
        return result
    }

    private static func rulesLocked() -> [ReplacementRule] {
        if let cache { return cache }
        var rules: [ReplacementRule]
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode([ReplacementRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        cache = rules
        return rules
    }

    private static func compile(_ rules: [ReplacementRule]) -> [(NSRegularExpression, String)] {
        rules.compactMap { rule in
            guard rule.enabled else { return nil }
            let variants = rule.variants.sorted { $0.count > $1.count }
            guard !variants.isEmpty else { return nil }
            let alternatives = variants.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            // Lookarounds on \p{L}\p{N} instead of \b so Romanian diacritics count as word characters.
            let pattern = rule.wholeWords
                ? "(?<![\\p{L}\\p{N}_])(?:\(alternatives))(?![\\p{L}\\p{N}_])"
                : "(?:\(alternatives))"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: rule.ignoreCase ? [.caseInsensitive] : [])
            else { return nil }
            return (regex, NSRegularExpression.escapedTemplate(for: rule.replace))
        }
    }
}

/// Observable wrapper used by the settings pane.
@MainActor
final class ReplacementRulesModel: ObservableObject {
    static let shared = ReplacementRulesModel()
    @Published var rules: [ReplacementRule] = TextReplacements.loadRules() {
        didSet { TextReplacements.saveRules(rules) }
    }
}
