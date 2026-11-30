import SwiftUI

struct SpeakerCountPicker: View {
    @ObservedObject private var library = TranscriptLibrary.shared

    var body: some View {
        ToolbarCapsulePicker(caption: "Vorbitori", symbol: "person.2.fill", valueTitle: library.speakerHint == 0 ? "Auto" : "\(library.speakerHint)",
                             selection: $library.speakerHint,
                             options: [(0, "Auto")] + (2...10).map { ($0, "\($0) vorbitori") })
            .help("Număr de vorbitori (indiciu pentru separare)")
    }
}

/// Two-line menu for the toolbar (icon, small caption, current value, chevron), inside the system's
/// Liquid Glass toolbar capsule. Plain button style: toolbar `Menu`s otherwise collapse a custom label to its title.
struct ToolbarCapsulePicker<Value: Hashable>: View {
    let caption: String
    var symbol: String = "slider.horizontal.3"
    let valueTitle: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        Menu {
            Picker(caption, selection: $selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            ToolbarCapsuleLabel(caption: caption, symbol: symbol, valueTitle: valueTitle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct ToolbarCapsuleLabel: View {
    let caption: String
    let symbol: String
    let valueTitle: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(caption).font(.system(size: 10)).foregroundStyle(.secondary)
                Text(valueTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 2).padding(.trailing, 6)
        .contentShape(Capsule())
    }
}

private struct ActionTile: View {
    let title: String
    let symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 0)
                Text(title).font(.headline).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .padding(14)
        }
        .buttonStyle(CardButtonStyle())
    }
}

struct HomeView: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var dictation = DictationController.shared
    @ObservedObject private var captions = LiveCaptionController.shared
    @Environment(\.openSettings) private var openSettings
    @State private var search = ""

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private var results: [TranscriptInfo] {
        library.items.filter {
            $0.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.searchText.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 24) {
                if query.isEmpty {
                    URLImportBar()
                    tiles
                    if library.items.isEmpty {
                        Text("Trage aici un fișier audio sau video, sau folosește „Deschide fișiere”.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                    } else {
                        TranscriptCardList(items: Array(library.items.prefix(20)))
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query).padding(.top, 60)
                } else {
                    TranscriptCardList(items: results)
                }
            }
        }
        .navigationTitle("Acasă")
        .searchable(text: $search, prompt: "Caută în transcrieri")
        .toolbar {
            // Separate items: each gets its own glass capsule.
            ToolbarItem(placement: .primaryAction) {
                ToolbarCapsulePicker(caption: "Model", symbol: "cpu", valueTitle: WhisperModels.title(for: settings.whisperModel),
                                     selection: $settings.whisperModel,
                                     options: WhisperModels.all
                                        .filter { $0.isDownloaded || $0.id == settings.whisperModel }
                                        .map { ($0.id, $0.title) })
                    .help("Modelul Whisper folosit pentru dictare și transcrieri")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                LanguageCapsulePicker(selection: $settings.transcriptLanguage)
                    .help("Limba transcrierilor din fișiere")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) { SpeakerCountPicker() }
        }
        .onChange(of: settings.whisperModel) {
            Task { try? await TranscriptionEngine.shared.prepare() }
        }
    }

    private var tiles: some View {
        GlassEffectContainer(spacing: 12) {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 320), spacing: 12)], spacing: 12) {
            ActionTile(title: "Înregistrare vocală", symbol: "mic.fill") {
                if dictation.phase == .idle { library.showingRecorder = true }
                else { library.errorMessage = "O dictare este în curs. Încearcă din nou după ce se termină." }
            }
            ActionTile(title: "Deschide fișiere", symbol: "folder.badge.plus") { library.chooseFiles() }
            ActionTile(title: "Audio din aplicații", symbol: "waveform.badge.mic") { CaptureCoordinator.shared.present(.appAudio) }
            ActionTile(title: "Înregistrare ședință", symbol: "person.2.wave.2.fill") { CaptureCoordinator.shared.present(.meeting) }
            ActionTile(title: captions.isRunning ? "Oprește subtitrarea live" : "Subtitrare live", symbol: "captions.bubble.fill") {
                captions.toggle()
            }
            ActionTile(title: "Dictare", symbol: "character.cursor.ibeam") {
                SettingsNavigator.open(.dictation, using: openSettings)
            }
            ActionTile(title: "Gestionează modele", symbol: "square.stack.3d.down.right") {
                SettingsNavigator.open(.models, using: openSettings)
            }
            ActionTile(title: "Persoane", symbol: "person.2") {
                SettingsNavigator.open(.people, using: openSettings)
            }
            ActionTile(title: "Export în lot", symbol: "square.and.arrow.up.on.square") {
                library.showingBatchExport = true
            }
        }
        }
    }
}
