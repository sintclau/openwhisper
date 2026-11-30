import SwiftUI

/// Prompt library used by "Prompturi" in the transcript AI tab.
struct AIPromptsSettingsPane: View {
    @ObservedObject private var library = AIPromptLibrary.shared

    var body: some View {
        Form {
            Section {
                Button { library.prompts.append(AIPrompt(name: "Prompt nou", text: "")) } label: {
                    Label("Adaugă prompt", systemImage: "plus")
                }
            } footer: {
                Text("Textul poate conține {{transcript}} ca să stabilești unde apare transcrierea; fără el, transcrierea este adăugată la final.")
            }

            ForEach($library.prompts) { $prompt in
                Section {
                    TextField("Nume", text: $prompt.name)
                    TextEditor(text: $prompt.text)
                        .frame(minHeight: 90)
                        .font(.body)
                    HStack {
                        Button { library.move(prompt.id, by: -1) } label: { Image(systemName: "arrow.up") }
                            .disabled(library.prompts.first?.id == prompt.id).help("Mută mai sus")
                        Button { library.move(prompt.id, by: 1) } label: { Image(systemName: "arrow.down") }
                            .disabled(library.prompts.last?.id == prompt.id).help("Mută mai jos")
                        Spacer()
                        Button("Șterge", role: .destructive) { library.prompts.removeAll { $0.id == prompt.id } }
                    }
                }
            }

            Section {
                Button("Restaurează prompturile implicite") { library.resetToDefaults() }
            }
        }
        .formStyle(.grouped)
    }
}
