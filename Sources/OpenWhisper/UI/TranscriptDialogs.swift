import SwiftUI

/// Rename / delete dialogs for transcripts, shared by the sidebar, list and detail views.
struct TranscriptManagementDialogs: ViewModifier {
    @Binding var renaming: TranscriptInfo?
    @Binding var deleting: TranscriptInfo?
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: renaming?.id) { _, _ in text = renaming?.title ?? "" }
            .alert("Redenumește transcrierea", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Titlu", text: $text)
                Button("Salvează") { if let r = renaming { TranscriptLibrary.shared.rename(r.id, to: text) } }
                Button("Anulează", role: .cancel) {}
            }
            .confirmationDialog("Ștergi transcrierea?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                presenting: deleting) { item in
                Button("Mută „\(item.title)” la Șterse recent", role: .destructive) { TranscriptLibrary.shared.delete(item.id) }
                Button("Anulează", role: .cancel) {}
            } message: { _ in Text("Transcrierea va fi mutată în „Șterse recent” și ștearsă definitiv după 30 de zile.") }
    }
}

extension View {
    func transcriptManagementDialogs(renaming: Binding<TranscriptInfo?>, deleting: Binding<TranscriptInfo?>) -> some View {
        modifier(TranscriptManagementDialogs(renaming: renaming, deleting: deleting))
    }
}
