import SwiftUI

struct PeopleSettingsPane: View {
    @ObservedObject private var store = SpeakerStore.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var renaming: SpeakerPerson?
    @State private var renameText = ""
    @State private var deleting: SpeakerPerson?

    var body: some View {
        Form {
            Section {
                if store.people.isEmpty {
                    Text("Nicio persoană încă. Etichetează paragrafe într-o transcriere pentru a învăța voci.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.people) { person in
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(SpeakerPalette.color(forName: person.name))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.name)
                            Text("\(person.samples.count) mostre vocale").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button("Redenumește…") { renameText = person.name; renaming = person }
                            Button("Șterge mostrele vocale") { store.clearSamples(person.id) }
                                .disabled(person.samples.isEmpty)
                            Divider()
                            Button("Șterge persoana…", role: .destructive) { deleting = person }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                }
            } header: { Text("Persoane cunoscute") }

            Section {
                HStack {
                    Slider(value: $settings.speakerMatchThreshold, in: 0.4...0.9, step: 0.01)
                    Text(String(format: "%.2f", settings.speakerMatchThreshold)).monospacedDigit().frame(width: 40)
                }
            } header: { Text("Prag de potrivire") } footer: {
                Text("Mai mare = mai strict la recunoașterea vocilor înregistrate.")
            }
        }
        .formStyle(.grouped)
        .alert("Redenumește persoana", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nume", text: $renameText)
            Button("Salvează") { if let p = renaming { store.rename(p.id, to: renameText) } }
            Button("Anulează", role: .cancel) {}
        }
        .confirmationDialog("Ștergi persoana?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { person in
            Button("Șterge „\(person.name)”", role: .destructive) { store.delete(person.id) }
            Button("Anulează", role: .cancel) {}
        }
    }
}
