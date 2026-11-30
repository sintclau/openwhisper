import Foundation

struct WhisperLanguage: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }
}

/// What the engine needs for one transcription: a forced language, or detection (optionally limited to `allowed`).
struct LanguageSelection {
    var language: String?
    var allowed: [String]?
}

/// Whisper's languages with Romanian names. A stored language choice is a Whisper code, `Languages.auto`
/// (detect among the allowed languages) or `Languages.autoAny` (detect among all).
enum Languages {
    static let auto = "auto"
    static let autoAny = "auto-any"

    private static let names: [String: String] = [
        "en": "Engleză", "zh": "Chineză", "de": "Germană", "es": "Spaniolă", "ru": "Rusă", "ko": "Coreeană",
        "fr": "Franceză", "ja": "Japoneză", "pt": "Portugheză", "tr": "Turcă", "pl": "Poloneză", "ca": "Catalană",
        "nl": "Olandeză", "ar": "Arabă", "sv": "Suedeză", "it": "Italiană", "id": "Indoneziană", "hi": "Hindi",
        "fi": "Finlandeză", "vi": "Vietnameză", "he": "Ebraică", "uk": "Ucraineană", "el": "Greacă", "ms": "Malaeză",
        "cs": "Cehă", "ro": "Română", "da": "Daneză", "hu": "Maghiară", "ta": "Tamilă", "no": "Norvegiană",
        "th": "Thailandeză", "ur": "Urdu", "hr": "Croată", "bg": "Bulgară", "lt": "Lituaniană", "la": "Latină",
        "mi": "Maori", "ml": "Malayalam", "cy": "Galeză", "sk": "Slovacă", "te": "Telugu", "fa": "Persană",
        "lv": "Letonă", "bn": "Bengaleză", "sr": "Sârbă", "az": "Azeră", "sl": "Slovenă", "kn": "Kannada",
        "et": "Estonă", "mk": "Macedoneană", "br": "Bretonă", "eu": "Bască", "is": "Islandeză", "hy": "Armeană",
        "ne": "Nepaleză", "mn": "Mongolă", "bs": "Bosniacă", "kk": "Kazahă", "sq": "Albaneză", "sw": "Swahili",
        "gl": "Galițiană", "mr": "Marathi", "pa": "Punjabi", "si": "Singhaleză", "km": "Khmeră", "sn": "Shona",
        "yo": "Yoruba", "so": "Somaleză", "af": "Afrikaans", "oc": "Occitană", "ka": "Georgiană", "be": "Belarusă",
        "tg": "Tadjică", "sd": "Sindhi", "gu": "Gujarati", "am": "Amharică", "yi": "Idiș", "lo": "Laoțiană",
        "uz": "Uzbecă", "fo": "Feroeză", "ht": "Creolă haitiană", "ps": "Paștună", "tk": "Turkmenă",
        "nn": "Norvegiană nynorsk", "mt": "Malteză", "sa": "Sanscrită", "lb": "Luxemburgheză", "my": "Birmaneză",
        "bo": "Tibetană", "tl": "Tagalog", "mg": "Malgașă", "as": "Asameză", "tt": "Tătară", "haw": "Hawaiană",
        "ln": "Lingala", "ha": "Hausa", "ba": "Bașkiră", "jw": "Javaneză", "su": "Sundaneză", "yue": "Cantoneză",
    ]

    /// Romanian and English first, then the rest by name.
    static let all: [WhisperLanguage] = {
        let pinned = ["ro", "en"]
        let rest = names.filter { !pinned.contains($0.key) }
            .map { WhisperLanguage(code: $0.key, name: $0.value) }
            .sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ro")) == .orderedAscending }
        return pinned.map { WhisperLanguage(code: $0, name: names[$0] ?? $0) } + rest
    }()

    static func name(_ code: String) -> String { names[code] ?? code }
    static func isValid(_ choice: String) -> Bool { choice == auto || choice == autoAny || names[choice] != nil }

    /// Menu title of a choice.
    static func title(_ choice: String) -> String {
        switch choice {
        case auto: return "Automat (limbile alese)"
        case autoAny: return "Automat (orice limbă)"
        default: return name(choice)
        }
    }

    /// Subtitle of the automatic choices: which languages they pick from.
    static func subtitle(_ choice: String, allowed: [String]) -> String? {
        switch choice {
        case auto: return allowed.isEmpty ? "Toate limbile" : allowed.map(name).joined(separator: ", ")
        case autoAny: return "Fără restricții"
        default: return nil
        }
    }

    /// Compact value for the toolbar capsule.
    static func shortTitle(_ choice: String, allowed: [String]) -> String {
        switch choice {
        case auto where allowed.isEmpty: return "Automat (orice)"
        case auto: return allowed.count <= 3 ? "Automat " + allowed.map { $0.uppercased() }.joined(separator: "/") : "Automat (\(allowed.count) limbi)"
        case autoAny: return "Automat (orice)"
        default: return name(choice)
        }
    }
}
