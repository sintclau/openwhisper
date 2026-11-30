import SwiftUI

/// Manage one known person (voice samples, rename, delete).
struct PersonDetailView: View {
    let personID: UUID
    @ObservedObject private var store = SpeakerStore.shared
    @State private var renaming = false
    @State private var renameText = ""
    @State private var deleting = false

    private var person: SpeakerPerson? { store.people.first { $0.id == personID } }

    var body: some View {
        Group {
            if let person {
                Form {
                    Section {
                        LabeledContent("Nume") {
                            HStack(spacing: 6) {
                                Circle().fill(SpeakerPalette.color(forName: person.name)).frame(width: 10, height: 10)
                                Text(person.name)
                            }
                        }
                        LabeledContent("Mostre vocale", value: "\(person.samples.count)")
                        LabeledContent("Actualizat", value: person.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    Section {
                        Button("Redenumește…") { renameText = person.name; renaming = true }
                        Button("Șterge mostrele vocale") { store.clearSamples(person.id) }
                            .disabled(person.samples.isEmpty)
                        Button("Șterge persoana…", role: .destructive) { deleting = true }
                    } footer: {
                        Text("Etichetează paragrafe într-o transcriere pentru ca aplicația să învețe vocea acestei persoane.")
                    }
                }
                .formStyle(.grouped)
                .navigationTitle(person.name)
                .alert("Redenumește persoana", isPresented: $renaming) {
                    TextField("Nume", text: $renameText)
                    Button("Salvează") { store.rename(person.id, to: renameText) }
                    Button("Anulează", role: .cancel) {}
                }
                .confirmationDialog("Ștergi persoana?", isPresented: $deleting) {
                    Button("Șterge „\(person.name)”", role: .destructive) {
                        store.delete(person.id)
                        TranscriptLibrary.shared.selection = .home
                    }
                    Button("Anulează", role: .cancel) {}
                }
            } else {
                ContentUnavailableView("Persoană negăsită", systemImage: "person.crop.circle.badge.questionmark")
            }
        }
    }
}
