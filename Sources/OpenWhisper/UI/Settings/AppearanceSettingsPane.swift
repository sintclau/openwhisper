import SwiftUI

/// "Personalizare": theme and how transcripts are displayed.
struct AppearanceSettingsPane: View {
    @AppStorage("appTheme") private var theme = AppTheme.system.rawValue
    @AppStorage("transcriptFont") private var font = TranscriptFont.system.rawValue
    @AppStorage("transcriptFontSize") private var fontSize = 16.0
    @AppStorage("transcriptLineSpacing") private var lineSpacing = 0.3
    @AppStorage("showTimestamps") private var showTimestamps = true
    @AppStorage("speakerPalette") private var palette = SpeakerPaletteChoice.standard.rawValue

    private var design: Font.Design { TranscriptFont(rawValue: font)?.design ?? .default }

    var body: some View {
        Form {
            Section("Temă") {
                Picker("Aspect", selection: $theme) {
                    ForEach(AppTheme.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: theme) { AppTheme.current.apply() }
            }

            Section("Text transcriere") {
                Picker("Font", selection: $font) {
                    ForEach(TranscriptFont.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Stepper(value: $fontSize, in: 12...28, step: 1) {
                    LabeledContent("Mărime implicită", value: "\(Int(fontSize)) pt")
                }
                LabeledContent("Spațiere rânduri") {
                    HStack {
                        Slider(value: $lineSpacing, in: 0...0.8, step: 0.05).frame(width: 160)
                        Text(String(format: "%.2f", lineSpacing)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36)
                    }
                }
                Toggle("Arată marcajele de timp", isOn: $showTimestamps)
            }

            Section("Previzualizare") {
                Text("Bună ziua, aceasta este o previzualizare a textului din transcriere. Bună ziua, aceasta este o previzualizare a textului din transcriere.")
                    .font(.system(size: fontSize, design: design))
                    .lineSpacing(fontSize * lineSpacing)
                    .padding(.vertical, 4)
            }

            Section {
                Picker("Culori vorbitori", selection: $palette) {
                    ForEach(SpeakerPaletteChoice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                HStack(spacing: 6) {
                    ForEach(Array((SpeakerPaletteChoice(rawValue: palette) ?? .standard).colors.enumerated()), id: \.offset) { _, c in
                        Circle().fill(c).frame(width: 16, height: 16)
                    }
                }
            } header: { Text("Vorbitori") } footer: {
                Text("Se aplică la următoarea deschidere a unei transcrieri.")
            }
        }
        .formStyle(.grouped)
    }
}
