import AppKit
import SwiftUI

/// Right-hand inspector: copy, speakers, display options and file info.
struct TranscriptInspector: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject private var store = SpeakerStore.shared
    @Binding var fontSize: Double
    @Binding var onlyLabeled: Bool
    @Binding var onlyFavorites: Bool
    @Binding var autoScroll: Bool
    let requestNewPerson: (UUID, LabelScope) -> Void
    @State private var copied = false
    @State private var replacedCount: Int?
    @State private var fillerCount: Int?
    @State private var ignoredCount: Int?
    @AppStorage("inspectorTab") private var tab = "details"

    private struct SpeakerSummary: Identifiable {
        let name: String
        let color: Color
        var count: Int
        let firstParagraph: UUID
        var id: String { name }
    }

    private var speakers: [SpeakerSummary] {
        var order: [String] = []
        var map: [String: SpeakerSummary] = [:]
        for p in vm.transcript.paragraphs {
            if map[p.displayName] == nil {
                order.append(p.displayName)
                map[p.displayName] = SpeakerSummary(name: p.displayName, color: SpeakerPalette.color(for: p), count: 0, firstParagraph: p.id)
            }
            map[p.displayName]?.count += 1
        }
        return order.compactMap { map[$0] }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $tab) {
                Text("Detalii").tag("details")
                Text("AI").tag("ai")
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 12).padding(.vertical, 8)
            if tab == "ai" { AIPanel(vm: vm) } else { detailsForm }
        }
    }

    private var detailsForm: some View {
        Form {
            Section {
                Button(action: copyAll) {
                    Label(copied ? "Copiat" : "Copiază transcrierea", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }

            Section("Persoane în transcriere") {
                ForEach(speakers) { s in
                    HStack(spacing: 8) {
                        Circle().fill(s.color).frame(width: 10, height: 10)
                        Text(s.name).lineLimit(1)
                        Spacer()
                        Text("\(s.count)").foregroundStyle(.secondary).monospacedDigit()
                        Menu {
                            ForEach(store.people) { person in
                                Button(person.name) { vm.assign(name: person.name, to: s.firstParagraph, scope: .cluster) }
                            }
                            if !store.people.isEmpty { Divider() }
                            Button("Persoană nouă…") { requestNewPerson(s.firstParagraph, .cluster) }
                        } label: { Image(systemName: "person.crop.circle.badge.plus") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Atribuie o persoană")
                    }
                }
            }

            Section {
                Button {
                    replacedCount = vm.applyReplacements()
                } label: {
                    Label("Aplică regulile pe această transcriere", systemImage: "arrow.left.arrow.right")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } header: { Text("Găsește și înlocuiește") } footer: {
                if let replacedCount {
                    Text(replacedCount == 0 ? "Nicio modificare." : "\(replacedCount) paragrafe modificate.")
                } else {
                    Text("Regulile se configurează în Setări › Găsește și înlocuiește.")
                }
            }

            Section {
                Button {
                    fillerCount = vm.removeFillers()
                } label: {
                    Label("Elimină cuvintele de umplutură", systemImage: "waveform.badge.minus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if vm.hasFillerBackup {
                    Button {
                        vm.restoreFillers()
                        fillerCount = nil
                    } label: {
                        Label("Anulează curățarea", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } header: { Text("Curățare automată") } footer: {
                if let fillerCount {
                    Text(fillerCount == 0 ? "Nicio ezitare găsită." : "\(fillerCount) paragrafe modificate.")
                } else {
                    Text("Elimină ăă, îî, mmm, hmm, uh, um. Cuvintele reale (gen, adică) rămân.")
                }
            }

            Section {
                Button {
                    ignoredCount = vm.applyIgnoredSegments()
                } label: {
                    Label("Aplică pe această transcriere", systemImage: "text.badge.minus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } header: { Text("Segmente ignorate") } footer: {
                if let ignoredCount {
                    Text(ignoredCount == 0 ? "Niciun segment de eliminat." : "\(ignoredCount) segmente eliminate.")
                } else {
                    Text("Elimină expresiile și paragrafele scurte din Setări › Segmente ignorate.")
                }
            }

            Section("Afișare") {
                Stepper(value: $fontSize, in: 12...28, step: 1) {
                    LabeledContent("Mărime text", value: "\(Int(fontSize)) pt")
                }
                Toggle("Doar paragrafe etichetate", isOn: $onlyLabeled)
                Toggle(isOn: $onlyFavorites) {
                    Label("Doar favorite (\(vm.favoriteCount))", systemImage: "star")
                }
                Toggle("Derulare automată la redare", isOn: $autoScroll)
            }

            Section("Informații") {
                LabeledContent("Durată", value: TimeFormat.short(vm.transcript.duration))
                LabeledContent("Model", value: vm.transcript.model)
                LabeledContent("Data", value: vm.transcript.date.formatted(date: .abbreviated, time: .shortened))
                if let folder = FolderStore.shared.name(of: vm.transcript.folderId) { LabeledContent("Folder", value: folder) }
                LabeledContent("Fișier") {
                    Button("Arată în Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([TranscriptStorage.audioURL(for: vm.transcript.id)])
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(TranscriptExporter.render(vm.transcript, as: .txt), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}
