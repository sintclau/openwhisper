import SwiftUI

struct IgnoredSegmentsSettingsPane: View {
    @ObservedObject private var model = IgnoredSegmentsModel.shared
    @State private var newPhrase = ""

    var body: some View {
        Form {
            Section {
                Toggle("Elimină segmentele ignorate la transcriere", isOn: $model.config.enabled)
                Stepper(value: $model.config.minWords, in: 0...10) {
                    LabeledContent("Elimină paragrafele sub", value: model.config.minWords == 0 ? "dezactivat" : "\(model.config.minWords) cuvinte")
                }
            } footer: {
                Text("Halucinațiile Whisper pe liniște (genericele de final, credite de subtitrare) sunt scoase din transcrierile noi. Acțiunea se poate rula și manual din inspector.")
            }

            Section {
                HStack {
                    TextField("Expresie nouă", text: $newPhrase, prompt: Text("ex. Abonați-vă la canal"))
                        .onSubmit(add)
                    Button("Adaugă", action: add).disabled(newPhrase.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(model.config.phrases, id: \.self) { phrase in
                    HStack {
                        Text(phrase)
                        Spacer()
                        Button { model.config.phrases.removeAll { $0 == phrase } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Șterge")
                    }
                }
                Button("Restaurează lista implicită") { model.config.phrases = IgnoredSegments.defaultPhrases }
            } header: { Text("Expresii ignorate") } footer: {
                Text("Se potrivește fără diacritice și majuscule. Înconjoară cu / / pentru o expresie regulată (ex. /subtitr\\w+ de .*/).")
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        let p = newPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !model.config.phrases.contains(p) else { return }
        model.config.phrases.append(p)
        newPhrase = ""
    }
}
