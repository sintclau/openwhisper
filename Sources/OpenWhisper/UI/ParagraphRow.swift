import SwiftUI

/// One transcript paragraph: speaker menu + timestamp header, then editable body text.
struct ParagraphRow: View {
    let paragraph: Paragraph
    let showHeader: Bool
    let query: String
    let fontSize: Double
    @ObservedObject var vm: TranscriptViewModel
    let people: [SpeakerPerson]
    let requestNewPerson: (UUID, LabelScope) -> Void

    @State private var draft = ""
    @State private var hovering = false
    @FocusState private var focused: Bool
    @AppStorage("transcriptFont") private var fontRaw = TranscriptFont.system.rawValue
    @AppStorage("transcriptLineSpacing") private var lineSpacing = 0.3
    @AppStorage("showTimestamps") private var showTimestamps = true
    @AppStorage("speakerPalette") private var palette = SpeakerPaletteChoice.standard.rawValue

    private var isActive: Bool { vm.activeId == paragraph.id }
    private var color: Color { _ = palette; return SpeakerPalette.color(for: paragraph) }
    private var isFavorite: Bool { paragraph.favorite == true }
    private var bodyFont: Font { .system(size: fontSize, design: (TranscriptFont(rawValue: fontRaw) ?? .system).design) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHeader {
                HStack(spacing: 10) {
                    speakerMenu
                    timestamp
                }
            }
            bodyText
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(isActive ? color.opacity(0.12) : .clear))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if !showHeader && (hovering || isActive) {
                    timestamp.padding(.horizontal, 8).padding(.vertical, 2)
                        .glassEffect(.regular, in: Capsule())
                }
                if hovering || isFavorite { starButton }
            }
            .padding(6)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onAppear { draft = paragraph.text }
        .onChange(of: paragraph.text) { _, t in if !focused { draft = t } }
    }

    @ViewBuilder private var bodyText: some View {
        if vm.showTranslation, let translated = vm.transcript.translation?.texts[paragraph.id.uuidString] {
            Text(translated)
                .font(bodyFont)
                .lineSpacing(fontSize * lineSpacing)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if query.isEmpty && isActive && vm.isPlaying && !focused {
            SpokenWordText(paragraph: paragraph, playback: vm.playback, color: color)
                .font(bodyFont)
                .lineSpacing(fontSize * lineSpacing)
                .onTapGesture {
                    // Tapping the text while it plays switches to editing.
                    vm.pause()
                    DispatchQueue.main.async { focused = true }
                }
        } else if query.isEmpty {
            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(bodyFont)
                .lineSpacing(fontSize * lineSpacing)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, f in if !f { commit() } }
        } else {
            Text(highlighted(paragraph.text))
                .font(bodyFont)
                .lineSpacing(fontSize * lineSpacing)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func commit() { vm.setText(paragraph.id, draft) }

    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        var from = text.startIndex
        while from < text.endIndex,
              let r = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
            if let lo = AttributedString.Index(r.lowerBound, within: result),
               let hi = AttributedString.Index(r.upperBound, within: result) {
                result[lo..<hi].backgroundColor = .yellow.opacity(0.45)
            }
            from = r.upperBound
        }
        return result
    }

    private var timestamp: some View {
        Button { vm.togglePlay(paragraph.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: isActive && vm.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 9))
                if showTimestamps || !showHeader { Text(TimeFormat.clock(paragraph.start)).font(.caption.monospacedDigit()) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Redă de aici")
    }

    private var starButton: some View {
        Button { vm.toggleFavorite(paragraph.id) } label: {
            Image(systemName: isFavorite ? "star.fill" : "star").foregroundStyle(isFavorite ? Color.yellow : .secondary)
        }
        .buttonStyle(.plain)
        .help(isFavorite ? "Elimină din favorite (⌘D)" : "Adaugă la favorite (⌘D)")
    }

    private var speakerMenu: some View {
        Menu {
            Menu("Doar acest paragraf") { choices(.paragraph) }
            Menu("Toate paragrafele lui \(Paragraph.clusterLabel(paragraph.clusterId))") { choices(.cluster) }
            if paragraph.labelSource == .manual {
                Divider()
                Button("Elimină eticheta") { vm.clearLabel(paragraph.id) }
            }
        } label: {
            HStack(spacing: 4) {
                if paragraph.labelSource == .manual { Image(systemName: "checkmark.seal.fill").font(.caption) }
                Text(paragraph.displayName).font(.system(size: max(13, fontSize - 2), weight: .semibold))
            }
            .foregroundStyle(color)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    @ViewBuilder private func choices(_ scope: LabelScope) -> some View {
        ForEach(people) { person in
            Button(person.name) { vm.assign(name: person.name, to: paragraph.id, scope: scope) }
        }
        if !people.isEmpty { Divider() }
        Button("Persoană nouă…") { requestNewPerson(paragraph.id, scope) }
    }
}

/// The playing paragraph's text with the word being spoken highlighted. Only this view observes the
/// playhead, so the rest of the transcript doesn't redraw on every tick.
private struct SpokenWordText: View {
    let paragraph: Paragraph
    @ObservedObject var playback: PlaybackController
    let color: Color

    var body: some View {
        Text(attributed)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributed: AttributedString {
        let text = paragraph.text
        var result = AttributedString(text)
        let spans = WordAlignment.spans(for: paragraph)
        guard let i = WordAlignment.current(spans, at: playback.currentTime) else { return result }
        // Spoken words keep the normal colour, upcoming ones are dimmed, the current one is marked.
        if let lo = AttributedString.Index(spans[i].range.upperBound, within: result) {
            result[lo...].foregroundColor = .secondary
        }
        if let lo = AttributedString.Index(spans[i].range.lowerBound, within: result),
           let hi = AttributedString.Index(spans[i].range.upperBound, within: result) {
            result[lo..<hi].backgroundColor = color.opacity(0.3)
            result[lo..<hi].foregroundColor = .primary
        }
        return result
    }
}
