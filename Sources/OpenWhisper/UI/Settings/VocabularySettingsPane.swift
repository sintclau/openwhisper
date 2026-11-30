import SwiftUI

struct VocabularySettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                TextEditor(text: $settings.vocabulary)
                    .font(.body)
                    .frame(minHeight: 160)
                    .scrollContentBackground(.hidden)
            } header: { Text("Termeni") } footer: {
                Text("Nume proprii și termeni tehnici, separați prin virgulă sau rând nou. Ajută Whisper și curățarea textului să scrie corect \(settings.vocabularyTerms.count) termeni.")
            }
        }
        .formStyle(.grouped)
    }
}
