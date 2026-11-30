import SwiftUI

struct ReplacementsSettingsPane: View {
    @ObservedObject private var model = ReplacementRulesModel.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                Toggle("Elimină automat cuvintele de umplutură la transcriere", isOn: $settings.autoRemoveFillers)
            } header: { Text("Cuvinte de umplutură") } footer: {
                Text("Elimină ezitările vocale (ăă, îî, mmm, hmm, uh, um). Acțiunea se poate anula pe fiecare transcriere din inspector.")
            }

            Section {
                Button { model.rules.append(ReplacementRule(find: "", replace: "")) } label: {
                    Label("Adaugă regulă", systemImage: "plus")
                }
            } footer: {
                Text("Regulile se aplică în ordine, pe transcrieri noi și pe dictări. Variantele se separă prin virgulă.")
            }

            ForEach($model.rules) { $rule in
                Section {
                    Toggle("Activă", isOn: $rule.enabled)
                    TextField("Caută", text: $rule.find, prompt: Text("variantă1, variantă2"))
                    TextField("Înlocuiește cu", text: $rule.replace)
                    Toggle("Doar cuvinte întregi", isOn: $rule.wholeWords)
                    Toggle("Ignoră majusculele", isOn: $rule.ignoreCase)
                    Button("Șterge regula", role: .destructive) {
                        model.rules.removeAll { $0.id == rule.id }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
