import Foundation

/// A user-defined way of rewriting dictated text ("Email formal", "Mesaj Slack scurt"…).
struct DictationPrompt: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var instruction: String
}

/// Chooses a dictation prompt automatically for an app (by bundle identifier).
struct DictationAppRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var bundleId: String
    var appName: String
    /// See `DictationPromptStore.Target`.
    var target: String
}

/// Dictation prompts and per-app rules, stored in `dictation-prompts.json`.
@MainActor
final class DictationPromptStore: ObservableObject {
    static let shared = DictationPromptStore()

    /// Target values: "" = global mode from Dictare settings, "builtin:light", "builtin:prompt" or a prompt UUID.
    enum Target {
        static let global = ""
        static let light = "builtin:light"
        static let prompt = "builtin:prompt"
    }

    @Published var prompts: [DictationPrompt] { didSet { save() } }
    @Published var rules: [DictationAppRule] { didSet { save() } }
    /// Target used when no app rule matches.
    @Published var defaultTarget: String { didSet { save() } }

    private struct File: Codable {
        var prompts: [DictationPrompt]
        var rules: [DictationAppRule]
        var defaultTarget: String
    }

    private static var fileURL: URL { AppSettings.supportDirectory.appendingPathComponent("dictation-prompts.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL), let f = try? JSONDecoder().decode(File.self, from: data) {
            prompts = f.prompts; rules = f.rules; defaultTarget = f.defaultTarget
        } else {
            prompts = [
                ("Email formal", "Rescrie textul ca un email formal și politicos, cu formulă de adresare și de încheiere, în aceeași limbă. Păstrează toate informațiile."),
                ("Mesaj Slack scurt", "Rescrie textul ca un mesaj Slack scurt, direct și prietenos, fără formule de politețe lungi. Maximum 2-3 propoziții."),
                ("Prompt pentru Claude", "Transformă textul într-un prompt clar pentru un asistent AI de programare: obiectiv, context, cerințe (ca listă) și criterii de acceptare, dar doar din ce a spus vorbitorul."),
            ].map { DictationPrompt(name: $0.0, instruction: $0.1) }
            rules = []
            defaultTarget = Target.global
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(File(prompts: prompts, rules: rules, defaultTarget: defaultTarget)) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }

    /// Cleanup style for the app that was frontmost when dictation started; nil = the global mode.
    func style(forBundle bundleId: String?) -> DictationTextCleaner.Style? {
        let target = bundleId.flatMap { id in rules.first { $0.bundleId == id }?.target } ?? defaultTarget
        switch target {
        case Target.light: return .mode(.light)
        case Target.prompt: return .mode(.prompt)
        default:
            return prompts.first { $0.id.uuidString == target }.map { .custom($0.instruction) }
        }
    }
}
