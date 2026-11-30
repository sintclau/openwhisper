import SwiftUI

/// Sidebar "Transcrieri": every transcript as day-grouped cards, searchable and sortable.
struct TranscriptListView: View {
    enum Sort: String, CaseIterable, Identifiable {
        case newest = "Cele mai noi", oldest = "Cele mai vechi", duration = "După durată"
        var id: String { rawValue }
    }

    /// Show only this folder's transcripts.
    var folder: UUID?
    /// Show only starred transcripts.
    var favoritesOnly = false

    @ObservedObject private var library = TranscriptLibrary.shared
    @ObservedObject private var folderStore = FolderStore.shared
    @AppStorage("listOnlyFavorites") private var onlyFavorites = false
    @AppStorage("transcriptSort") private var sortRaw = Sort.newest.rawValue
    @State private var search = ""

    private var sort: Sort { Sort(rawValue: sortRaw) ?? .newest }

    private var scope: [TranscriptInfo] {
        library.items.filter { (folder == nil || $0.folderId == folder) && (!(favoritesOnly || onlyFavorites) || $0.isFavorite) }
    }

    private var title: String {
        folder.flatMap { folderStore.name(of: $0) } ?? (favoritesOnly ? "Favorite" : "Transcrieri")
    }

    private var filtered: [TranscriptInfo] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let matches = q.isEmpty ? scope : scope.filter {
            $0.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.searchText.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        switch sort {
        case .newest: return matches.sorted { $0.date > $1.date }
        case .oldest: return matches.sorted { $0.date < $1.date }
        case .duration: return matches.sorted { $0.duration > $1.duration }
        }
    }

    var body: some View {
        Group {
            if scope.isEmpty {
                ContentUnavailableView("Nicio transcriere", systemImage: folder != nil ? "folder" : favoritesOnly ? "star" : "text.justify.leading",
                                       description: Text(folder != nil ? "Trage o transcriere peste folder sau folosește „Mută în folder”."
                                                         : favoritesOnly ? "Marchează transcrieri cu steluța din meniul lor."
                                                         : "Importă un fișier audio sau video din Acasă."))
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                PageScroll {
                    TranscriptCardList(items: filtered, showDuration: true, grouped: sort != .duration)
                }
            }
        }
        .searchable(text: $search, prompt: "Caută în istoric…")
        .navigationTitle(title)
        .navigationSubtitle("\(scope.count) transcrieri")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sortare", selection: $sortRaw) {
                        ForEach(Sort.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.inline)
                    if !favoritesOnly { Toggle("Doar favorite", isOn: $onlyFavorites) }
                } label: { Label("Sortare", systemImage: "line.3.horizontal.decrease") }
                    .help("Sortare și filtrare")
                Button { library.chooseFiles() } label: { Label("Importă fișier…", systemImage: "square.and.arrow.down") }
            }
        }
    }
}
