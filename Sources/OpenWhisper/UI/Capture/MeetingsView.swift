import SwiftUI

/// Sidebar "Ședințe": transcripts recorded with "Înregistrare ședință".
struct MeetingsView: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @State private var search = ""

    private var meetings: [TranscriptInfo] {
        let all = library.items.filter { $0.kind == .meeting }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.searchText.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    var body: some View {
        Group {
            if !library.items.contains(where: { $0.kind == .meeting }) {
                ContentUnavailableView {
                    Label("Nicio ședință", systemImage: "person.2.wave.2")
                } description: {
                    Text("Înregistrează o ședință (microfon + sunet de sistem) și apare aici.")
                } actions: {
                    Button("Înregistrează ședință") { CaptureCoordinator.shared.present(.meeting) }
                }
            } else if meetings.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                PageScroll { TranscriptCardList(items: meetings, showDuration: true) }
            }
        }
        .searchable(text: $search, prompt: "Caută în ședințe…")
        .navigationTitle("Ședințe")
        .navigationSubtitle("\(library.items.filter { $0.kind == .meeting }.count) ședințe")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { CaptureCoordinator.shared.present(.meeting) } label: {
                    Label("Înregistrează ședință", systemImage: "record.circle")
                }
            }
        }
    }
}
