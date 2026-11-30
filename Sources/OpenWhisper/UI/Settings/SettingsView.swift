import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, shortcuts, watchedFolders, microphone, dictation, liveCaptions, models, people, vocabulary, replacements, ignoredSegments, aiPrompts, dictationPrompts

    var id: String { rawValue }

    enum Group: String, CaseIterable {
        case general = "GENERAL"
        case audio = "AUDIO"
        case transcription = "TRANSCRIERE"
    }

    var group: Group {
        switch self {
        case .general, .appearance, .shortcuts, .watchedFolders: return .general
        case .microphone, .dictation, .liveCaptions, .dictationPrompts: return .audio
        case .models, .people, .vocabulary, .replacements, .ignoredSegments, .aiPrompts: return .transcription
        }
    }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Personalizare"
        case .shortcuts: return "Scurtături"
        case .watchedFolders: return "Foldere urmărite"
        case .liveCaptions: return "Subtitrare live"
        case .microphone: return "Microfon"
        case .dictation: return "Dictare"
        case .models: return "Modele locale"
        case .people: return "Persoane"
        case .vocabulary: return "Vocabular"
        case .replacements: return "Găsește și înlocuiește"
        case .ignoredSegments: return "Segmente ignorate"
        case .aiPrompts: return "Prompturi AI"
        case .dictationPrompts: return "Prompturi dictare"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintbrush.fill"
        case .shortcuts: return "command"
        case .watchedFolders: return "folder.badge.gearshape"
        case .liveCaptions: return "captions.bubble.fill"
        case .microphone: return "mic.fill"
        case .dictation: return "character.cursor.ibeam"
        case .models: return "cpu"
        case .people: return "person.2.fill"
        case .vocabulary: return "text.book.closed.fill"
        case .replacements: return "arrow.left.arrow.right"
        case .ignoredSegments: return "text.badge.minus"
        case .aiPrompts: return "sparkles"
        case .dictationPrompts: return "text.bubble.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .cyan
        case .shortcuts: return Color(white: 0.45)
        case .watchedFolders: return .blue
        case .liveCaptions: return .red
        case .microphone: return .purple
        case .dictation: return .pink
        case .models: return .green
        case .people: return .teal
        case .vocabulary: return .orange
        case .replacements: return .indigo
        case .ignoredSegments: return .brown
        case .aiPrompts: return .purple
        case .dictationPrompts: return .red
        }
    }

    /// Extra words matched by the settings search.
    var keywords: String {
        switch self {
        case .general: return "dock login pornire folder date"
        case .appearance: return "temă luminos întunecat font mărime text spațiere culori vorbitori marcaje timp"
        case .shortcuts: return "hotkey tastatură push-to-talk"
        case .watchedFolders: return "watch folder automat director import export"
        case .liveCaptions: return "captions subtitrări sunet sistem microfon text mărime opacitate"
        case .microphone: return "intrare dispozitiv audio"
        case .dictation: return "lipire accesibilitate curățare llm mlx ollama limbă"
        case .models: return "whisper descărcare model"
        case .people: return "vorbitori voci prag"
        case .vocabulary: return "termeni nume"
        case .replacements: return "regex corectare cuvinte umplutură"
        case .ignoredSegments: return "halucinații whisper subtitrare filtru expresii cuvinte puține"
        case .aiPrompts: return "rezumat chat traducere llm șabloane"
        case .dictationPrompts: return "aplicație email slack mod reguli"
        }
    }
}

/// Opens the Settings window on a given pane.
enum SettingsNavigator {
    static let storageKey = "settingsPane"

    static func open(_ pane: SettingsPane, using openSettings: OpenSettingsAction) {
        UserDefaults.standard.set(pane.rawValue, forKey: storageKey)
        openSettings()
    }
}

/// White SF Symbol on a colored rounded square, as in System Settings.
struct SettingsIconTile: View {
    let pane: SettingsPane

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// System-Settings-style window: searchable sidebar of colored panes + grouped-form detail.
struct SettingsView: View {
    @AppStorage(SettingsNavigator.storageKey) private var paneRaw = SettingsPane.general.rawValue
    @State private var search = ""

    private var selection: Binding<SettingsPane?> {
        Binding(get: { SettingsPane(rawValue: paneRaw) ?? .general },
                set: { if let pane = $0 { paneRaw = pane.rawValue } })
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private func matches(_ pane: SettingsPane) -> Bool {
        query.isEmpty
            || pane.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            || pane.keywords.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                ForEach(SettingsPane.Group.allCases, id: \.self) { group in
                    let panes = SettingsPane.allCases.filter { $0.group == group && matches($0) }
                    if !panes.isEmpty {
                        Section(group.rawValue) {
                            ForEach(panes) { pane in
                                Label { Text(pane.title) } icon: { SettingsIconTile(pane: pane) }
                                    .tag(pane)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $search, placement: .sidebar, prompt: "Caută în setări")
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            let pane = SettingsPane(rawValue: paneRaw) ?? .general
            paneView(pane)
                .navigationTitle(pane.title)
        }
        .frame(minWidth: 780, idealWidth: 840, minHeight: 520, idealHeight: 600)
    }

    @ViewBuilder private func paneView(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsPane()
        case .appearance: AppearanceSettingsPane()
        case .shortcuts: ShortcutsSettingsPane()
        case .watchedFolders: WatchedFoldersSettingsPane()
        case .liveCaptions: LiveCaptionsSettingsPane()
        case .microphone: MicrophoneSettingsPane()
        case .dictation: DictationSettingsPane()
        case .models: ModelsSettingsPane()
        case .people: PeopleSettingsPane()
        case .vocabulary: VocabularySettingsPane()
        case .replacements: ReplacementsSettingsPane()
        case .ignoredSegments: IgnoredSegmentsSettingsPane()
        case .aiPrompts: AIPromptsSettingsPane()
        case .dictationPrompts: DictationPromptsSettingsPane()
        }
    }
}
