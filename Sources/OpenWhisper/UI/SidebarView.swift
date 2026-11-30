import SwiftUI

struct SidebarView: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @ObservedObject private var speakers = SpeakerStore.shared
    @ObservedObject private var folders = FolderStore.shared
    @State private var addingFolder = false
    @State private var newFolderName = ""
    @State private var renamingFolder: TranscriptFolder?
    @State private var deletingFolder: TranscriptFolder?
    @State private var renaming: TranscriptInfo?
    @State private var deleting: TranscriptInfo?
    @State private var addingPerson = false
    @State private var newPersonName = ""

    private func icon(_ name: String) -> some View {
        Image(systemName: name).foregroundStyle(Color.accentColor)
    }

    /// Sidebar row with a custom gray rounded selection (the system one is accent-blue).
    private func row<Icon: View>(_ item: SidebarItem, _ title: String, badge: Int = 0,
                                 @ViewBuilder icon: () -> Icon) -> some View {
        let selected = library.selection == item
        return Button { library.selection = item } label: {
            Label {
                Text(title).lineLimit(1).fontWeight(selected ? .semibold : .regular)
            } icon: { icon() }
            .font(.system(size: 14))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .badge(badge)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.11) : .clear)
                .padding(.horizontal, 10)
        )
    }

    private func row(_ item: SidebarItem, _ title: String, systemImage: String, badge: Int = 0) -> some View {
        row(item, title, badge: badge) { icon(systemImage) }
    }

    var body: some View {
        List {
            row(.home, "Acasă", systemImage: "house")
            row(.queue, "Coadă", systemImage: "list.bullet.rectangle",
                badge: library.job == nil ? 0 : 1 + library.pending.count)

            if !library.openedItems.isEmpty {
                Section("Deschise") {
                    ForEach(library.openedItems.prefix(6)) { item in
                        row(.transcript(item.id), item.title, systemImage: "doc.text")
                            .draggable(FolderStore.dragPrefix + item.id)
                            .contextMenu {
                                Button("Redenumește…") { renaming = item }
                                Menu("Mută în folder") { FolderMenuItems(ids: [item.id], current: item.folderId) }
                                Button("Șterge…", role: .destructive) { deleting = item }
                            }
                    }
                }
            }

            Section("Istoric") {
                row(.transcripts, "Transcrieri", systemImage: "text.justify.leading")
                row(.favorites, "Favorite", systemImage: "star")
                row(.meetings, "Ședințe", systemImage: "person.2.wave.2")
                row(.dictations, "Dictări", systemImage: "character.cursor.ibeam")
                row(.trash, "Șterse recent", systemImage: "trash", badge: library.trash.count)
            }

            Section("Foldere") {
                ForEach(folders.folders) { folder in
                    row(.folder(folder.id), folder.name, badge: library.items.filter { $0.folderId == folder.id }.count) {
                        icon("folder")
                    }
                    .dropDestination(for: String.self) { payload, _ in
                        let ids = payload.filter { $0.hasPrefix(FolderStore.dragPrefix) }.map { String($0.dropFirst(FolderStore.dragPrefix.count)) }
                        for id in ids { library.move(id, toFolder: folder.id) }
                        return !ids.isEmpty
                    }
                    .contextMenu {
                        Button("Redenumește…") { renamingFolder = folder }
                        Button("Șterge folderul…", role: .destructive) { deletingFolder = folder }
                    }
                }
                Button {
                    newFolderName = ""
                    addingFolder = true
                } label: {
                    Label { Text("Folder nou") } icon: { icon("folder.badge.plus") }
                        .font(.system(size: 14))
                        .padding(.vertical, 7).padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
            }

            Section("Persoane") {
                ForEach(speakers.people) { person in
                    row(.person(person.id), person.name) {
                        Image(systemName: "person.crop.circle.fill")
                            .foregroundStyle(SpeakerPalette.color(forName: person.name))
                    }
                }
                Button {
                    newPersonName = ""
                    addingPerson = true
                } label: {
                    Label { Text("Adaugă persoană") } icon: { icon("person.badge.plus") }
                        .font(.system(size: 14))
                        .padding(.vertical, 7).padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SettingsLink {
                Label("Setări", systemImage: "gearshape")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 6)
        }
        .transcriptManagementDialogs(renaming: $renaming, deleting: $deleting)
        .alert("Folder nou", isPresented: $addingFolder) {
            TextField("Nume", text: $newFolderName)
            Button("Creează") { if let f = folders.add(newFolderName) { library.selection = .folder(f.id) } }
            Button("Anulează", role: .cancel) {}
        }
        .alert("Redenumește folderul", isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } })) {
            TextField("Nume", text: $newFolderName)
            Button("Salvează") { if let f = renamingFolder { folders.rename(f.id, to: newFolderName) } }
            Button("Anulează", role: .cancel) {}
        }
        .onChange(of: renamingFolder) { _, f in newFolderName = f?.name ?? "" }
        .confirmationDialog("Ștergi folderul?", isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }),
                            presenting: deletingFolder) { folder in
            Button("Șterge „\(folder.name)”", role: .destructive) {
                if library.selection == .folder(folder.id) { library.selection = .transcripts }
                folders.delete(folder.id)
            }
            Button("Anulează", role: .cancel) {}
        } message: { _ in Text("Transcrierile din folder nu se șterg; rămân în Transcrieri.") }
        .alert("Persoană nouă", isPresented: $addingPerson) {
            TextField("Nume", text: $newPersonName)
            Button("Adaugă") {
                speakers.enroll(name: newPersonName, embeddings: [])
                if let p = speakers.people.first(where: { $0.name.caseInsensitiveCompare(newPersonName.trimmingCharacters(in: .whitespaces)) == .orderedSame }) {
                    library.selection = .person(p.id)
                }
            }
            Button("Anulează", role: .cancel) {}
        } message: { Text("Vocea se învață când etichetezi paragrafe într-o transcriere.") }
    }
}
