import SwiftUI

/// The main window: source-list sidebar + content, with drag & drop import.
struct MainWindowView: View {
    @ObservedObject private var library = TranscriptLibrary.shared
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var capture = CaptureCoordinator.shared
    @State private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            VStack(spacing: 0) {
                if let job = library.job, library.selection != .queue {
                    JobCard(job: job, pending: library.pending.count) { library.cancelImport() }
                        .padding([.horizontal, .top], 16)
                        .padding(.bottom, 4)
                }
                detail
            }
        }
        .onAppear { AppTheme.current.apply() }
        .background(WindowAccessor { MainWindow.register(window: $0, open: openWindow) })
        .dropDestination(for: URL.self) { urls, _ in
            library.importFiles(urls)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $library.showingRecorder) { VoiceRecorderSheet() }
        .sheet(isPresented: $library.showingBatchExport) { BatchExportSheet() }
        .sheet(item: $capture.sheet) { CaptureSheet(mode: $0) }
        .alert("Eroare", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(library.errorMessage ?? "") }
    }

    @ViewBuilder private var detail: some View {
        switch library.selection ?? .home {
        case .home:
            HomeView()
        case .queue:
            QueueView()
        case .transcripts:
            TranscriptListView()
        case .favorites:
            TranscriptListView(favoritesOnly: true)
        case .folder(let id):
            TranscriptListView(folder: id).id(id)
        case .dictations:
            DictationHistoryView()
        case .meetings:
            MeetingsView()
        case .trash:
            TrashView()
        case .transcript(let id):
            if let vm = library.viewModel(for: id) {
                TranscriptDetailView(vm: vm).id(id)
            } else {
                HomeView()
            }
        case .person(let id):
            PersonDetailView(personID: id)
        }
    }
}
