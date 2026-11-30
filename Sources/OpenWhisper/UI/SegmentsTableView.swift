import SwiftUI

/// "Segmente" view: every paragraph as a table row (start, end, speaker, editable text, duration).
struct SegmentsTableView: View {
    @ObservedObject var vm: TranscriptViewModel
    let paragraphs: [Paragraph]
    @State private var selection: Set<UUID> = []
    @State private var confirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { selection = vm.mergeSegments(selection).map { [$0] } ?? selection } label: { Label("Îmbină", systemImage: "arrow.triangle.merge") }
                    .disabled(!vm.canMerge(selection))
                    .help("Îmbină segmentele adiacente selectate")
                SplitButton(vm: vm, playback: vm.playback, selection: selection)
                Button(role: .destructive) { confirmingDelete = true } label: { Label("Șterge", systemImage: "trash") }
                    .disabled(selection.isEmpty)
                Spacer()
                Text(selection.isEmpty ? "\(paragraphs.count) segmente" : "\(selection.count) selectate")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            Table(paragraphs, selection: $selection) {
                TableColumn("Start") { p in
                    HStack(spacing: 4) {
                        Image(systemName: "speaker.wave.2.fill").font(.caption2).opacity(vm.activeId == p.id && vm.isPlaying ? 1 : 0)
                        Text(TimeFormat.clock(p.start)).monospacedDigit()
                    }
                }.width(min: 80, ideal: 90, max: 110)
                TableColumn("Sfârșit") { p in Text(TimeFormat.clock(p.end)).monospacedDigit() }.width(min: 70, ideal: 80, max: 100)
                TableColumn("Vorbitor") { p in
                    Text(p.displayName).foregroundStyle(SpeakerPalette.color(for: p)).fontWeight(.medium).lineLimit(1)
                }.width(min: 90, ideal: 120, max: 200)
                TableColumn("Text") { p in SegmentTextField(text: p.text) { vm.setText(p.id, $0) } }
                TableColumn("Durată") { p in
                    Text(String(format: "%.1f s", max(0, p.end - p.start))).monospacedDigit().foregroundStyle(.secondary)
                }.width(min: 56, ideal: 64, max: 80)
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                if vm.canMerge(ids) { Button("Îmbină segmentele") { selection = vm.mergeSegments(ids).map { [$0] } ?? ids } }
                if let id = ids.first, ids.count == 1 {
                    Button(vm.transcript.paragraphs.first { $0.id == id }?.favorite == true ? "Elimină din favorite" : "Adaugă la favorite") { vm.toggleFavorite(id) }
                }
                if !ids.isEmpty { Button("Șterge", role: .destructive) { selection = ids; confirmingDelete = true } }
            } primaryAction: { ids in
                if let id = ids.first { vm.togglePlay(id) }
            }
            .onChange(of: selection) { _, ids in
                guard ids.count == 1, let id = ids.first, let p = vm.transcript.paragraphs.first(where: { $0.id == id }) else { return }
                vm.playback.seek(to: p.start)
            }
            .onDeleteCommand { if !selection.isEmpty { confirmingDelete = true } }
        }
        .confirmationDialog("Ștergi \(selection.count) segmente?", isPresented: $confirmingDelete) {
            Button("Șterge", role: .destructive) {
                vm.deleteSegments(selection)
                selection = []
            }
            Button("Anulează", role: .cancel) {}
        } message: { Text("Textul lor dispare din transcriere.") }
    }

}

/// Text cell that commits on return or when focus leaves, so typing does not rebuild the table.
private struct SegmentTextField: View {
    let text: String
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .focused($focused)
            .onAppear { draft = text }
            .onChange(of: text) { _, t in if !focused { draft = t } }
            .onSubmit { commit(draft) }
            .onChange(of: focused) { _, f in if !f { commit(draft) } }
    }
}

/// Observes playback time so it enables only when the playhead sits inside a splittable segment.
private struct SplitButton: View {
    @ObservedObject var vm: TranscriptViewModel
    @ObservedObject var playback: PlaybackController
    let selection: Set<UUID>

    private var candidates: [Paragraph] {
        selection.count == 1 ? vm.transcript.paragraphs.filter { selection.contains($0.id) } : vm.transcript.paragraphs
    }

    private var target: Paragraph? {
        let t = playback.currentTime
        return candidates.first { $0.start + 0.05 < t && t < $0.end - 0.05 && $0.text.split(whereSeparator: \.isWhitespace).count >= 2 }
    }

    var body: some View {
        Button {
            if let target { vm.splitSegment(target.id, at: playback.currentTime) }
        } label: { Label("Împarte la poziția curentă", systemImage: "scissors") }
            .disabled(target == nil)
            .help("Mută capul de redare în segment și împarte-l acolo")
    }
}
