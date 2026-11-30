import AppKit
import SwiftUI

/// Reading-oriented transcript editor with playback bar, search, export and inspector.
struct TranscriptDetailView: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject private var store = SpeakerStore.shared
    @ObservedObject private var library = TranscriptLibrary.shared

    @AppStorage("transcriptFontSize") private var fontSize = 16.0
    @AppStorage("transcriptAutoScroll") private var autoScroll = true
    @AppStorage("transcriptInspector") private var showInspector = true
    @AppStorage("transcriptViewMode") private var mode = "editor"
    @State private var onlyLabeled = false
    @State private var onlyFavorites = false
    @State private var exportSheet: ExportSheetKind?
    @State private var search = ""
    @State private var newPerson: (id: UUID, scope: LabelScope)?
    @State private var newName = ""
    @State private var renaming: TranscriptInfo?
    @State private var deleting: TranscriptInfo?

    private enum ExportSheetKind: String, Identifiable {
        case options, speakers
        var id: String { rawValue }
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private var visible: [Paragraph] {
        vm.transcript.paragraphs.filter { p in
            (!onlyLabeled || p.speakerName != nil)
            && (!onlyFavorites || p.favorite == true)
            && (query.isEmpty || p.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
        }
    }

    var body: some View {
        let paragraphs = visible
        VStack(spacing: 0) {
            TranscriptVideoPanel(vm: vm, playback: vm.playback)
            if mode == "segments" {
                SegmentsTableView(vm: vm, paragraphs: paragraphs)
            } else {
                editor(paragraphs)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar(playback: vm.playback) }
        .searchable(text: $search, prompt: "Caută în transcriere")
        .navigationTitle(vm.transcript.title)
        .navigationSubtitle("\(vm.transcript.date.formatted(date: .abbreviated, time: .shortened)) · \(TimeFormat.short(vm.transcript.duration))")
        .toolbarTitleMenu {
            Button("Redenumește…") { renaming = TranscriptInfo(vm.transcript) }
            Menu("Mută în folder") { FolderMenuItems(ids: [vm.transcript.id], current: vm.transcript.folderId) }
            Button("Șterge…", role: .destructive) { deleting = TranscriptInfo(vm.transcript) }
        }
        .inspector(isPresented: $showInspector) {
            TranscriptInspector(vm: vm, fontSize: $fontSize, onlyLabeled: $onlyLabeled, onlyFavorites: $onlyFavorites, autoScroll: $autoScroll) {
                newPerson = ($0, $1); newName = ""
            }
            .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Vizualizare", selection: $mode) {
                    Text("Editor").tag("editor")
                    Text("Segmente").tag("segments")
                }
                .pickerStyle(.segmented)
                .help("Editor de text sau tabel de segmente")
                if vm.transcript.translation != nil {
                    Picker("Afișare", selection: $vm.showTranslation) {
                        Text("Original").tag(false)
                        Text("Traducere").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .help("Comută între textul original și traducere")
                }
                Button { vm.toggleTranscriptFavorite() } label: {
                    Label("Favorită", systemImage: vm.transcript.isFavorite == true ? "star.fill" : "star")
                }
                .help(vm.transcript.isFavorite == true ? "Elimină transcrierea din favorite" : "Adaugă transcrierea la favorite")
                Button { vm.reidentify() } label: { Label("Re-identifică", systemImage: "person.crop.circle.badge.questionmark") }
                    .help("Re-potrivește paragrafele neetichetate manual cu vocile cunoscute")
                Menu {
                    Button("Exportă…") { exportSheet = .options }
                    Button("Exportă pe vorbitori…") { exportSheet = .speakers }
                    Section(vm.showTranslation ? "Copiază traducerea" : "Copiază") {
                        ForEach(ExportFormat.allCases.filter(\.isText)) { f in Button(f.title) { copy(f) } }
                    }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }
                    .help("Arată / ascunde inspectorul")
            }
        }
        .background {
            Button("") { if let id = vm.activeId { vm.toggleFavorite(id) } }
                .keyboardShortcut("d", modifiers: .command)
                .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
        }
        .onDisappear { vm.stop() }
        .transcriptManagementDialogs(renaming: $renaming, deleting: $deleting)
        .sheet(item: $exportSheet) { kind in
            switch kind {
            case .options: ExportSheet(vm: vm)
            case .speakers: SpeakerExportSheet(vm: vm)
            }
        }
        .alert("Persoană nouă", isPresented: Binding(get: { newPerson != nil }, set: { if !$0 { newPerson = nil } })) {
            TextField("Nume", text: $newName)
            Button("Adaugă") { if let n = newPerson { vm.assign(name: newName, to: n.id, scope: n.scope) } }
            Button("Anulează", role: .cancel) {}
        } message: { Text("Vocea va fi memorată pentru identificări viitoare.") }
    }

    private func editor(_ paragraphs: [Paragraph]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !query.isEmpty {
                        Text("\(paragraphs.count) paragrafe găsite").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(Array(paragraphs.enumerated()), id: \.element.id) { i, p in
                        let sameAsPrevious = query.isEmpty && !onlyLabeled && !onlyFavorites && i > 0 && paragraphs[i - 1].displayName == p.displayName
                        ParagraphRow(paragraph: p, showHeader: !sameAsPrevious, query: query, fontSize: fontSize,
                                     vm: vm, people: store.people) { newPerson = ($0, $1); newName = "" }
                            .id(p.id)
                    }
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: vm.activeId) { _, id in
                guard autoScroll, vm.isPlaying, let id else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func copy(_ format: ExportFormat) {
        var options = ExportOptions.saved
        options.format = format
        options.useTranslation = vm.showTranslation
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(TranscriptExporter.render(vm.transcript, options: options), forType: .string)
    }
}
