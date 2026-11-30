import SwiftUI

/// "Mută în folder" menu content for one or more transcripts.
struct FolderMenuItems: View {
    let ids: [String]
    var current: UUID?
    @ObservedObject private var store = FolderStore.shared

    var body: some View {
        if store.folders.isEmpty {
            Text("Niciun folder (creează unul în bara laterală)")
        }
        ForEach(store.folders) { folder in
            Button {
                for id in ids { TranscriptLibrary.shared.move(id, toFolder: folder.id) }
            } label: {
                if current == folder.id { Label(folder.name, systemImage: "checkmark") } else { Text(folder.name) }
            }
        }
        if current != nil {
            Divider()
            Button("Scoate din folder") { for id in ids { TranscriptLibrary.shared.move(id, toFolder: nil) } }
        }
    }
}
