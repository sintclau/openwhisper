import Foundation

/// Output of a prompt run on a transcript.
struct AIResult: Identifiable, Codable {
    var id = UUID()
    var title: String
    var text: String
    var date = Date()
}

struct ChatMessage: Identifiable, Codable {
    var id = UUID()
    /// "user" or "assistant".
    var role: String
    var text: String
    var date = Date()
}

/// Paragraph-by-paragraph translation, keyed by `Paragraph.id.uuidString`.
struct TranscriptTranslation: Codable {
    var language: String
    var texts: [String: String]
    var date = Date()
}

struct AIPrompt: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    /// May contain `{{transcript}}`; otherwise the transcript is appended.
    var text: String
}

/// Prompt library stored in `prompts.json`.
@MainActor
final class AIPromptLibrary: ObservableObject {
    static let shared = AIPromptLibrary()

    @Published var prompts: [AIPrompt] { didSet { save() } }

    private static var fileURL: URL { AppSettings.supportDirectory.appendingPathComponent("prompts.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL), let decoded = try? JSONDecoder().decode([AIPrompt].self, from: data) {
            prompts = decoded
        } else {
            prompts = Self.seeds
        }
    }

    func resetToDefaults() { prompts = Self.seeds }

    func move(_ id: UUID, by offset: Int) {
        guard let i = prompts.firstIndex(where: { $0.id == id }), prompts.indices.contains(i + offset) else { return }
        prompts.swapAt(i, i + offset)
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(prompts) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    private static let seeds: [AIPrompt] = [
        ("Rezumat", "Scrie un rezumat clar al transcrierii în 5-8 propoziții, urmat de 3-6 puncte cheie. Folosește numele vorbitorilor."),
        ("Puncte de acțiune", "Extrage toate sarcinile și acțiunile convenite. Pentru fiecare: ce trebuie făcut, responsabilul (dacă reiese) și termenul (dacă e menționat). Răspunde ca listă cu bifă (- [ ])."),
        ("Email follow-up", "Scrie un email de follow-up politicicos și concis către participanți: mulțumiri, rezumatul discuției, deciziile luate și pașii următori cu responsabili. Include un subiect potrivit."),
        ("Minută de ședință", "Redactează o minută de ședință în Markdown: Participanți, Subiecte discutate, Decizii, Acțiuni (cu responsabil și termen), Subiecte rămase deschise."),
        ("Întrebări și răspunsuri", "Transformă conținutul transcrierii într-o listă de întrebări frecvente: formulează întrebările importante care apar sau reies din discuție și răspunde la fiecare pe baza transcrierii."),
        ("Postare LinkedIn", "Scrie o postare LinkedIn captivantă (maxim 1300 de caractere) pe baza ideilor principale din transcriere: o primă frază care atrage atenția, 3-5 idei scurte și o încheiere cu o întrebare pentru public. Fără hashtag-uri excesive."),
        ("Traducere în engleză", "Tradu integral transcrierea în limba engleză, păstrând numele vorbitorilor și marcajele de timp. Nu rezuma și nu omite nimic."),
    ].map { AIPrompt(name: $0.0, text: $0.1) }
}
